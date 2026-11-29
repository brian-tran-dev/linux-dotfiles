// Optional installed-OpenCode integration. All model endpoints and auth are fake/local.
import { mkdtemp, mkdir, readFile, rm, symlink, writeFile } from "node:fs/promises"
import net from "node:net"
import { createServer } from "node:http"
import path from "node:path"

const root = await mkdtemp("/tmp/opencode/codex-native-")
const plugin = path.resolve(import.meta.dir, "../plugins/codex-usage")
const executable = Bun.which("opencode")!
const activations: unknown[] = []
const quota = net.createServer(client => {
  client.on("error", () => {})
  client.once("data", bytes => {
    activations.push(JSON.parse(bytes.toString()))
    client.end('{"version":2}\n')
  })
})
await new Promise<void>(resolve => quota.listen(`${root}/usage.sock`, resolve))
let serial = 0
let http = 0
let ws = 0
const calls: { transport: string; child: boolean; launch: boolean; backgroundResult: boolean; activationsAtStart: number }[] = []

function frames(request: any, transport: string) {
  const child = (request.input ?? []).some((item: any) => item.role === "user" && JSON.stringify(item).includes("FIXTURE_CHILD_WORK"))
  const continuation = (request.input ?? []).some((item: any) => item.type === "function_call_output")
  const backgroundResult = (request.input ?? []).some((item: any) => {
    const text = JSON.stringify(item)
    return text.includes("<background-result") && text.includes("FIXTURE_CHILD_RESULT")
  })
  const launch = !child && !continuation && !backgroundResult
  calls.push({ transport, child, launch, backgroundResult, activationsAtStart: activations.length })
  const id = `resp_fixture_${++serial}`
  if (launch) {
    const tool = (request.tools ?? []).find((tool: any) => tool.name === "subagent")
    if (!tool) throw new Error(`Native subagent tool missing: ${JSON.stringify(request.tools)}`)
    const arguments_ = JSON.stringify({ agent: "general", description: "Local fixture child", prompt: "FIXTURE_CHILD_WORK" })
    const item = { id: `fc_${serial}`, type: "function_call", call_id: `call_${serial}`, name: "subagent", arguments: arguments_, status: "completed" }
    return [
      { type: "response.created", response: { id, status: "in_progress", output: [] } },
      { type: "response.output_item.added", output_index: 0, item: { ...item, arguments: "", status: "in_progress" } },
      { type: "response.function_call_arguments.delta", item_id: item.id, output_index: 0, delta: arguments_ },
      { type: "response.function_call_arguments.done", item_id: item.id, output_index: 0, arguments: arguments_ },
      { type: "response.output_item.done", output_index: 0, item },
      { type: "response.completed", response: { id, object: "response", status: "completed", output: [item],
        usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 } } },
    ].map((frame, sequence_number) => ({ ...frame, sequence_number }))
  }
  const text = child ? "FIXTURE_CHILD_RESULT" : "fixture success"
  const message = { id: `msg_${serial}`, type: "message", role: "assistant", status: "completed",
    content: [{ type: "output_text", text, annotations: [] }] }
  return [
    { type: "response.created", response: { id, status: "in_progress", output: [] } },
    { type: "response.output_item.added", output_index: 0, item: { ...message, status: "in_progress", content: [] } },
    { type: "response.content_part.added", item_id: message.id, output_index: 0, content_index: 0,
      part: { type: "output_text", text: "", annotations: [] } },
    { type: "response.output_text.delta", item_id: message.id, output_index: 0, content_index: 0, delta: text },
    { type: "response.output_text.done", item_id: message.id, output_index: 0, content_index: 0, text },
    { type: "response.output_item.done", output_index: 0, item: message },
    { type: "response.completed", response: { id, object: "response", status: "completed", output: [message],
      usage: { input_tokens: 1, output_tokens: 1, total_tokens: 2 } } },
  ].map((frame, sequence_number) => ({ ...frame, sequence_number }))
}

const model = Bun.serve({
  hostname: "127.0.0.1", port: 0,
  async fetch(request, server) {
    if (request.headers.get("upgrade") === "websocket" && server.upgrade(request)) return
    if (request.method !== "POST") return new Response("not found", { status: 404 })
    http++
    const events = frames(await request.json(), "http")
    return new Response(events.map(frame => `event: ${frame.type}\ndata: ${JSON.stringify(frame)}\n\n`).join(""),
      { headers: { "content-type": "text/event-stream" } })
  },
  websocket: {
    message(socket, bytes) {
      ws++
      const request = JSON.parse(bytes.toString())
      for (const frame of frames(request.response ?? request, "websocket")) socket.send(JSON.stringify(frame))
    },
  },
})

// Node's HTTP server lets the fixture truly omit Content-Type on the wire;
// Bun supplies a default for an empty header, which doesn't reproduce the bug.
const headerlessModel = createServer(async (request, response) => {
  let body = ""
  for await (const chunk of request) body += chunk.toString()
  http++
  const events = frames(JSON.parse(body), "http")
  response.writeHead(200)
  response.end(events.map(frame => `event: ${frame.type}\ndata: ${JSON.stringify(frame)}\n\n`).join(""))
})
await new Promise<void>(resolve => headerlessModel.listen(0, "127.0.0.1", resolve))
const headerlessPort = (headerlessModel.address() as { port: number }).port

try {
  for (const transport of ["http", "websocket"]) {
    const directory = `${root}/${transport}`
    for (const name of ["config/opencode/plugins", "data", "cache", "state", "runtime", "project", "home"]) {
      await mkdir(`${directory}/${name}`, { recursive: true })
    }
    await symlink(plugin, `${directory}/config/opencode/plugins/codex-usage`)
    await writeFile(`${directory}/config/opencode/plugins/probe.ts`, `
      import { Plugin } from "@opencode/plugin"
      import { appendFileSync } from "node:fs"
      export default Plugin.define({id:"fixture.probe",async setup(ctx){
        await ctx.session.hook("title", e => { e.result = "fixture" })
        for (const hook of ["http.response","experimental.ws.receive"]) await ctx.session.hook(hook,e=>{
          if(hook === "experimental.ws.receive" && !e.frame.includes("response.completed")) return
          appendFileSync(${JSON.stringify(`${directory}/hooks.jsonl`)},JSON.stringify({hook,sessionID:e.sessionID,kind:e.kind})+"\\n")
        })
      }})
    `)
    await writeFile(`${directory}/config/opencode/opencode.json`, JSON.stringify({
      $schema: "https://opencode.ai/config.json", model: "fixture/model",
      providers: { fixture: { name: "Local fake model", env: ["FIXTURE_API_KEY"],
        package: "@opencode/ai/providers/openai/responses",
        settings: { baseURL: `http://127.0.0.1:${transport === "http" ? headerlessPort : model.port}/v1`, transport, encoding: "none" },
        models: { model: { name: "Fixture", capabilities: { tools: true }, limit: { context: 32768, output: 1024 } } },
      } },
    }))
    const env = {
      HOME: `${directory}/home`, PATH: process.env.PATH!, LANG: "C.UTF-8", FIXTURE_API_KEY: "fake-local-only",
      XDG_CONFIG_HOME: `${directory}/config`, XDG_DATA_HOME: `${directory}/data`,
      XDG_CACHE_HOME: `${directory}/cache`, XDG_STATE_HOME: `${directory}/state`, XDG_RUNTIME_DIR: `${directory}/runtime`,
      OPENCODE_CODEX_USAGE_SOCKET: `${root}/usage.sock`,
    }
    async function cli(args: string[]) {
      const process = Bun.spawn([executable, ...args], { cwd: `${directory}/project`, env, stdout: "pipe", stderr: "pipe" })
      const timer = setTimeout(() => process.kill(), 25000)
      const [stdout, stderr, code] = await Promise.all([new Response(process.stdout).text(), new Response(process.stderr).text(), process.exited])
      clearTimeout(timer)
      if (code !== 0) throw new Error(`${transport} CLI failed (${code}): ${stdout}\n${stderr}`)
      return stdout
    }
    const before = activations.length
    const created = JSON.parse(await cli(["api", "--standalone", "post", "/api/session", "--data", JSON.stringify({
      title: "fixture parent", location: { directory: `${directory}/project` }, model: { providerID: "fixture", id: "model" },
    })]))
    const parent = (created.data ?? created).id
    await cli(["run", "--standalone", "--auto", "--session", parent, "--title", "fixture parent", "--model", "fixture/model", "fixture parent response"])
    // The parent can respond while its child is still running. Every completed
    // response, including any such interim response, must activate exactly once.
    const transportCalls = calls.filter(call => call.transport === transport)
    const expectedActivations = transportCalls.length
    for (let i = 0; i < 100 && activations.length < before + expectedActivations; i++) await Bun.sleep(10)
    if (activations.length !== before + expectedActivations) throw new Error(`Expected ${expectedActivations} ${transport} activations, got ${activations.length - before}: ${JSON.stringify(transportCalls)}`)
    const observed = (await readFile(`${directory}/hooks.jsonl`, "utf8")).trim().split("\n").map(line => JSON.parse(line))
    const expected = transport === "http" ? "http.response" : "experimental.ws.receive"
    const matching = observed.filter(event => event.hook === expected)
    const ids = new Set(matching.map(event => event.sessionID))
    if (matching.length !== expectedActivations || ids.size !== 2 || !ids.has(parent)) {
      throw new Error(`Missing ${transport} parent/child hooks: ${JSON.stringify(observed)}`)
    }
    const children = transportCalls.filter(call => call.child)
    const resultIndex = transportCalls.findIndex(call => call.backgroundResult)
    if (!transportCalls[0]?.launch || transportCalls.filter(call => call.launch).length !== 1 ||
        children.length !== 1 || resultIndex <= transportCalls.indexOf(children[0])) {
      throw new Error(`Expected a parent launch, child response and subsequent background result: ${JSON.stringify(transportCalls)}`)
    }
    if (!transportCalls.slice(1).some(call => call.activationsAtStart >= before + 1)) {
      throw new Error(`Parent tool response did not activate independently of turn completion: ${JSON.stringify(transportCalls)}`)
    }
    console.log(`PASS: installed OpenCode ${transport}: ${expectedActivations} responses including parent and background subagent; one asynchronous activation each.`)
  }
  if (http !== calls.filter(call => call.transport === "http").length ||
      ws !== calls.filter(call => call.transport === "websocket").length ||
      activations.length !== calls.length ||
      activations.some(value => JSON.stringify(value) !== '{"action":"activate"}')) {
    throw new Error(`Unexpected transport/actions: ${JSON.stringify({ http, ws, activations, calls })}`)
  }
} catch (error) {
  console.error(`Isolated diagnostics retained at ${root}`)
  throw error
} finally {
  model.stop(true)
  headerlessModel.close()
  quota.close()
}
await rm(root, { recursive: true, force: true })

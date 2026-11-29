import { afterAll, expect, mock, test } from "bun:test"
import { mkdtemp, rm } from "node:fs/promises"
import net from "node:net"

// OpenCode injects this package at runtime; only the definition wrapper is mocked.
mock.module("@opencode/plugin", () => ({ Plugin: { define: (plugin: unknown) => plugin } }))
mock.module("@opencode/plugin/rpc", () => ({ Rpc: { define: (rpc: unknown) => rpc } }))
const { default: plugin } = await import("./index")
const directory = await mkdtemp("/tmp/opencode/codex-hooks-")
afterAll(() => rm(directory, { recursive: true, force: true }))

async function until(predicate: () => boolean) {
  for (let attempt = 0; attempt < 200 && !predicate(); attempt++) await Bun.sleep(5)
  expect(predicate()).toBe(true)
}

test("main/child response hooks activate per call, preserve transport, deduplicate, and dispose", async () => {
  const path = `${directory}/usage.sock`
  const old = process.env.OPENCODE_CODEX_USAGE_SOCKET
  process.env.OPENCODE_CODEX_USAGE_SOCKET = path
  const requests: unknown[] = []
  const server = net.createServer(client => {
    client.on("error", () => {})
    client.once("data", bytes => {
      requests.push(JSON.parse(bytes.toString()))
      client.end('{"version":2}\n')
    })
  })
  await new Promise<void>(resolve => server.listen(path, resolve))
  const hooks = new Map<string, (event: any) => void>()
  const removed: string[] = []
  const rpc = { register: async () => ({ dispose: async () => {} }) }
  const cleanup = await plugin.setup({ rpc, session: { hook: async (name: string, callback: any) => {
    hooks.set(name, callback)
    return { dispose: async () => { removed.push(name) } }
  } } } as any)
  try {
    expect([...hooks.keys()]).toEqual(["http.response", "experimental.ws.receive"])
    for (const [sessionID, id] of [["parent", "main_tool"], ["child", "child_tool"], ["parent", "main_final"]]) {
      const text = `data: ${JSON.stringify({ type: "response.completed", response: { status: "completed", id } })}\n\n`
      const event = { sessionID, kind: "primary", request: new Request("http://local/responses", { method: "POST" }),
        response: new Response(text, { headers: { "content-type": "text/event-stream" } }) }
      hooks.get("http.response")!(event)
      const before = requests.length
      expect(await event.response.text()).toBe(text)
      await until(() => requests.length === before + 1)
    }
    const ws = (sessionID: string, id: string, type = "response.completed") => {
      const event = { sessionID, frame: JSON.stringify({ type, response: { id, status: "completed" } }) }
      const original = event.frame
      hooks.get("experimental.ws.receive")!(event)
      expect(event.frame).toBe(original)
    }
    ws("parent", "main_tool") // Same HTTP/WS response must not count twice.
    ws("child", "ws_child", "response.created")
    ws("child", "ws_child")
    ws("child", "ws_child", "response.done")
    await until(() => requests.length === 4)
    expect(requests).toEqual(Array(4).fill({ action: "activate" }))
    await cleanup!()
    ws("child", "after_dispose")
    expect(removed).toEqual(["http.response", "experimental.ws.receive"])
    expect(requests.length).toBe(4)
    process.env.OPENCODE_CODEX_USAGE_SOCKET = `${directory}/missing.sock`
    // A missing collector is isolated from the inference path.
    const isolated = await plugin.setup({ rpc, session: { hook: async (name: string, callback: any) => {
      hooks.set(name, callback); return { dispose: async () => {} }
    } } } as any)
    ws("parent", "unavailable")
    await isolated!()
  } finally {
    if (old === undefined) delete process.env.OPENCODE_CODEX_USAGE_SOCKET
    else process.env.OPENCODE_CODEX_USAGE_SOCKET = old
    server.close()
  }
})

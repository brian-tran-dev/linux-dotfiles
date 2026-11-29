import { describe, expect, test } from "bun:test"
import { completedResponse, observeResponse } from "./activity"

const encoder = new TextEncoder()
const event = (frame: unknown) => `data: ${JSON.stringify(frame)}\n\n`
const complete = (id = "resp_1") => ({ type: "response.completed", response: { id, status: "completed", output: [] } })

function stream(type = "text/event-stream", status = 200, signal?: AbortSignal) {
  let source!: ReadableStreamDefaultController<Uint8Array>
  let cancelled = false
  const original = new Response(new ReadableStream<Uint8Array>({
    start(controller) { source = controller }, cancel() { cancelled = true },
  }), { status, headers: { ...(type ? { "content-type": type } : {}), "x-preserved": "yes" } })
  const calls: (string | undefined)[] = []
  const response = observeResponse(original, id => calls.push(id), signal)
  return { source, response, calls, original, cancelled: () => cancelled }
}

describe("per-response stream observation", () => {
  test("headerless production responses still activate at their SSE terminal event", async () => {
    const s = stream("")
    expect(s.original.headers.get("content-type")).toBeNull()
    const reader = s.response.body!.getReader()
    const token = event({ type: "response.output_text.delta", delta: "partial" })
    s.source.enqueue(encoder.encode(token))
    expect((await reader.read()).value).toEqual(encoder.encode(token))
    expect(s.calls).toEqual([])
    const terminal = event(complete("headerless"))
    s.source.enqueue(encoder.encode(terminal))
    expect((await reader.read()).value).toEqual(encoder.encode(terminal))
    expect(s.calls).toEqual(["headerless"])
    s.source.close(); await reader.read()
    expect(s.calls).toEqual(["headerless"])
  })
  test("headerless errors, truncated streams, and cancellation never activate", async () => {
    for (const text of [
      event({ type: "response.failed", response: { status: "failed" } }),
      event({ type: "response.output_text.delta", delta: "partial" }),
      JSON.stringify({ error: { message: "HTTP 200 error" } }), "ordinary text",
    ]) {
      const s = stream("")
      s.source.enqueue(encoder.encode(text)); s.source.close()
      expect(await s.response.text()).toBe(text)
      expect(s.calls).toEqual([])
    }
    const s = stream("")
    await s.response.body!.cancel()
    expect(s.calls).toEqual([])
    expect(s.original.body!.locked).toBe(false)
    const json = stream("")
    json.source.enqueue(encoder.encode(JSON.stringify({ object: "response", id: "json", status: "completed" })))
    const reader = json.response.body!.getReader()
    await reader.read()
    expect(json.calls).toEqual([])
    json.source.close(); await reader.read()
    expect(json.calls).toEqual(["json"])
  })
  test("no activation at headers or tokens; terminal tool-call response activates once with unchanged bytes", async () => {
    const s = stream()
    expect(s.calls).toEqual([])
    expect(s.response.headers.get("x-preserved")).toBe("yes")
    const reader = s.response.body!.getReader()
    const token = event({ type: "response.output_text.delta", delta: "xin chào 👋" })
    s.source.enqueue(encoder.encode(token))
    expect((await reader.read()).value).toEqual(encoder.encode(token))
    expect(s.calls).toEqual([])
    const terminal = event({ ...complete(), response: { ...complete().response,
      output: [{ type: "function_call", name: "read", arguments: "{}" }] } })
    const bytes = encoder.encode(terminal)
    for (const part of [bytes.slice(0, 17), bytes.slice(17)]) {
      s.source.enqueue(part)
      expect((await reader.read()).value).toEqual(part)
    }
    expect(s.calls).toEqual(["resp_1"])
    s.source.enqueue(encoder.encode(event(complete())))
    await reader.read()
    s.source.close()
    await reader.read()
    expect(s.calls).toEqual(["resp_1"])
    expect(s.original.body!.locked).toBe(false)
  })
  test("arbitrary chunk boundaries, CRLF, comments, and event names are preserved", async () => {
    const s = stream()
    const text = ': ping\r\nevent: response.completed\r\ndata: {"response":{"id":"r","status":"completed"}}\r\n\r\n'
    const bytes = encoder.encode(text)
    const reading = s.response.text()
    for (const byte of bytes) s.source.enqueue(new Uint8Array([byte]))
    s.source.close()
    expect(await reading).toBe(text)
    expect(s.calls).toEqual(["r"])
  })
  test("failed, incomplete, truncated, HTTP errors, and JSON errors do not activate", async () => {
    for (const text of [event({ type: "response.failed", response: { status: "failed" } }),
      event({ type: "response.incomplete", response: { status: "incomplete" } }),
      event({ type: "error", error: { message: "failed" } }) + event(complete()),
      event({ type: "response.output_text.delta", delta: "partial" }),
      event({ choices: [{ delta: { content: "partial" } }] }) + "data: [DONE]\n\n",
    ]) {
      const s = stream()
      s.source.enqueue(encoder.encode(text)); s.source.close()
      expect(await s.response.text()).toBe(text)
      expect(s.calls).toEqual([])
    }
    for (const [text, status] of [[JSON.stringify({ error: { message: "failed" } }), 200],
      [JSON.stringify(complete()), 500], ["not JSON", 200], ["{}", 200]] as const) {
      const s = stream("application/json", status)
      s.source.enqueue(encoder.encode(text)); s.source.close()
      await s.response.text()
      expect(s.calls).toEqual([])
    }
  })
  test("cancelled/aborted and broken streams do not activate or retain reader locks", async () => {
    const s = stream()
    await s.response.body!.cancel()
    expect(s.cancelled()).toBe(true)
    expect(s.calls).toEqual([])
    expect(s.original.body!.locked).toBe(false)
    const pending = stream()
    const pendingReader = pending.response.body!.getReader()
    const read = pendingReader.read()
    await pendingReader.cancel("cancel while awaiting data")
    expect((await read).done).toBe(true)
    expect(pending.calls).toEqual([])
    expect(pending.original.body!.locked).toBe(false)
    const abort = new AbortController()
    const a = stream("text/event-stream", 200, abort.signal)
    abort.abort()
    a.source.enqueue(encoder.encode(event(complete()))); a.source.close()
    await a.response.text()
    expect(a.calls).toEqual([])
    const broken = stream()
    const reading = broken.response.text()
    broken.source.error(new Error("connection dropped"))
    await expect(reading).rejects.toThrow("connection dropped")
    expect(broken.calls).toEqual([])
    expect(broken.original.body!.locked).toBe(false)
  })
  test("chat tool-call responses wait for DONE, Anthropic for stop, Gemini for EOF", async () => {
    for (const [first, last] of [
      [event({ id: "chat", choices: [{ delta: {}, finish_reason: "tool_calls" }] }), "data: [DONE]\n\n"],
      [event({ type: "message_delta", delta: { stop_reason: "tool_use" } }), event({ type: "message_stop" })],
    ]) {
      const s = stream()
      const reader = s.response.body!.getReader()
      s.source.enqueue(encoder.encode(first)); await reader.read()
      expect(s.calls).toEqual([])
      s.source.enqueue(encoder.encode(last)); await reader.read()
      expect(s.calls.length).toBe(1)
      s.source.close(); await reader.read()
      expect(s.calls.length).toBe(1)
    }
    const g = stream()
    const reader = g.response.body!.getReader()
    g.source.enqueue(encoder.encode(event({ candidates: [{ finishReason: "STOP" }] })))
    await reader.read()
    expect(g.calls).toEqual([])
    g.source.close(); await reader.read()
    expect(g.calls.length).toBe(1)
  })
  test("recognized JSON successes activate only at EOF", async () => {
    for (const value of [{ object: "response", status: "completed", id: "json" },
      { choices: [{ message: { content: "ok" }, finish_reason: "stop" }] },
      { type: "message", stop_reason: "end_turn" }, { candidates: [{ finishReason: "STOP" }] }]) {
      const s = stream("application/json")
      const reader = s.response.body!.getReader()
      s.source.enqueue(encoder.encode(JSON.stringify(value))); await reader.read()
      expect(s.calls).toEqual([])
      s.source.close(); await reader.read()
      expect(s.calls.length).toBe(1)
    }
  })
  test("oversized envelopes fail closed without dropping bytes", async () => {
    const s = stream()
    const text = event({ type: "response.completed", response: { status: "completed", output: "x".repeat(2 * 1024 * 1024) } })
    s.source.enqueue(encoder.encode(text)); s.source.close()
    expect(await s.response.text()).toBe(text)
    expect(s.calls).toEqual([])
    const noNewline = stream()
    const reader = noNewline.response.body!.getReader()
    noNewline.source.enqueue(encoder.encode('data: ' + 'x'.repeat(2 * 1024 * 1024)))
    await reader.read()
    noNewline.source.enqueue(encoder.encode('\n\n' + event(complete())))
    await reader.read()
    noNewline.source.close(); await reader.read()
    expect(noNewline.calls).toEqual([])
  })
})

test("WebSocket completion detection only accepts successful terminal envelopes", () => {
  expect(completedResponse(complete())).toEqual({ id: "resp_1" })
  expect(completedResponse({ ...complete(), type: "response.done" })).toEqual({ id: "resp_1" })
  for (const value of [null, {}, { type: "response.created" }, { type: "response.output_text.delta" },
    { ...complete(), response: { status: "cancelled" } }, { ...complete(), response: { error: {} } },
  ]) expect(completedResponse(value)).toBeUndefined()
})

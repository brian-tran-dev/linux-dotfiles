function record(value: unknown): value is Record<string, any> {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

// Inspect only protocol envelopes. Never log/store response text or change frames.
export function completedResponse(frame: unknown): { id?: string } | undefined {
  if (!record(frame)) return
  if (frame.type !== "response.completed" && frame.type !== "response.done") return
  if (!record(frame.response) || frame.response.error
    || (frame.response.status !== undefined && frame.response.status !== "completed")) return
  return { id: typeof frame.response.id === "string" ? frame.response.id : undefined }
}

class CompletionObserver {
  private buffer = ""
  private event = ""
  private data: string[] = []
  private size = 0
  private invalid = false
  private failed = false
  private completed = false
  private chat = false
  private chatFinished = false
  private gemini = false
  private id?: string
  private decoder = new TextDecoder()

  constructor(private notify: (id?: string) => void) {}

  private finish(id?: string) {
    if (this.failed || this.completed) return
    this.completed = true
    this.notify(id)
  }

  private dispatch() {
    const data = this.data.join("\n")
    const invalid = this.invalid
    const event = this.event
    this.data = []
    this.event = ""
    this.size = 0
    this.invalid = false
    if (invalid) {
      this.failed = true
      return
    }
    if (data === "[DONE]") {
      if (this.chat && this.chatFinished) this.finish(this.id)
      return
    }
    let frame: unknown
    try { frame = JSON.parse(data) } catch { return }
    if (!record(frame)) return
    const type = frame.type ?? event
    if (frame.error || ["error", "response.failed", "response.incomplete"].includes(type)) {
      this.failed = true
      return
    }
    const completion = completedResponse({ ...frame, type })
    if (completion) this.finish(completion.id)
    if (type === "message_start" && record(frame.message)) this.id = frame.message.id
    if (type === "message_stop") this.finish(this.id) // Anthropic SSE.
    if (Array.isArray(frame.choices)) {
      this.chat = true
      if (typeof frame.id === "string") this.id = frame.id
      if (frame.choices.some((choice: unknown) => record(choice) && typeof choice.finish_reason === "string")) {
        this.chatFinished = true
      }
    }
    if (jsonCompleted(frame)) this.gemini = Array.isArray(frame.candidates)
  }

  feed(bytes: Uint8Array) {
    this.buffer += this.decoder.decode(bytes, { stream: true })
    let end: number
    while ((end = this.buffer.indexOf("\n")) >= 0) {
      const line = this.buffer.slice(0, end).replace(/\r$/, "")
      this.buffer = this.buffer.slice(end + 1)
      if (!line) this.dispatch()
      else if (line.startsWith("event:")) this.event = line.slice(6).trim()
      else if (line.startsWith("data:")) {
        this.size += line.length
        if (this.size > 2 * 1024 * 1024) {
          this.invalid = true
          this.data = []
        }
        if (!this.invalid) this.data.push(line.slice(5).replace(/^ /, ""))
      }
    }
    // Bound memory even for a malformed peer that never sends an SSE newline.
    if (this.buffer.length > 2 * 1024 * 1024) {
      this.buffer = ""
      this.invalid = true
    }
  }

  end() {
    if (this.buffer.trim() || this.data.length) {
      this.feed(new TextEncoder().encode("\n\n"))
    }
    if (this.gemini) this.finish()
  }
}

function jsonCompleted(value: unknown): boolean {
  if (!record(value) || value.error) return false
  if (value.object === "response") return value.status === "completed"
  if (Array.isArray(value.choices) && value.choices.length > 0) {
    return value.choices.every((choice: unknown) => record(choice) && typeof choice.finish_reason === "string")
  }
  if (value.type === "message") return typeof value.stop_reason === "string"
  if (Array.isArray(value.candidates) && value.candidates.length > 0) {
    return value.candidates.every((candidate: unknown) => record(candidate) && typeof candidate.finishReason === "string")
  }
  return false
}

export function observeResponse(response: Response, notify: (id?: string) => void, signal?: AbortSignal): Response {
  if (!response.ok || !response.body || signal?.aborted) return response
  const type = (response.headers.get("content-type") ?? "").toLowerCase()
  const sse = type.includes("text/event-stream")
  // Native ChatGPT responses can reach the hook without Content-Type. Inspect
  // known protocol envelopes anyway; never infer success from HTTP 200 alone.
  const headerless = type.trim() === ""
  if (!sse && !headerless && !type.includes("application/json")) return response
  const reader = response.body.getReader()
  let cancelled = false
  let json = ""
  let oversized = false
  const decoder = new TextDecoder()
  const observer = new CompletionObserver(id => {
    if (!cancelled && !signal?.aborted) notify(id)
  })
  const body = new ReadableStream<Uint8Array>({
    async pull(controller) {
      try {
        const chunk = await reader.read()
        if (chunk.done) {
          if (!cancelled && !signal?.aborted) {
            if (sse || headerless) observer.end()
            if (!sse && !oversized) {
              try {
                const value = JSON.parse(json + decoder.decode())
                if (jsonCompleted(value)) notify(typeof value.id === "string" ? value.id : undefined)
              } catch { /* HTTP 200 error/malformed bodies are not successful calls. */ }
            }
          }
          reader.releaseLock()
          controller.close()
          return
        }
        if (sse || headerless) observer.feed(chunk.value)
        if (!sse && !oversized) {
          json += decoder.decode(chunk.value, { stream: true })
          if (json.length > 2 * 1024 * 1024) {
            oversized = true
            json = ""
          }
        }
        controller.enqueue(chunk.value)
      } catch (error) {
        reader.releaseLock()
        controller.error(error)
      }
    },
    async cancel(reason) {
      cancelled = true
      await reader.cancel(reason)
      reader.releaseLock()
    },
  }, { highWaterMark: 0 })
  return new Response(body, { status: response.status, statusText: response.statusText, headers: response.headers })
}

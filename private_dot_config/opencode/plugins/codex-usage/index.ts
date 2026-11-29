import { Plugin } from "@opencode/plugin"
import { completedResponse, observeResponse } from "./activity"
import { activate, usageSocket } from "./bridge"
import { ActivityStatus } from "./rpc"

export default Plugin.define({
  id: "local.codex-usage.activity",
  async setup(context) {
    let disposed = false
    const diagnostics = {
      loadedAt: new Date().toISOString(), socket: usageSocket(),
      httpResponses: 0, websocketFrames: 0, completions: 0,
      activationSuccesses: 0, activationFailures: 0, lastActivationError: null as string | null,
      lastCompletionAt: null as string | null,
      lastHttp: null as { method: string; status: number; contentType: string; signalAborted: boolean; observed: boolean } | null,
    }
    const status = await context.rpc.register(ActivityStatus, { status: async () => structuredClone(diagnostics) })
    const seen = new Set<string>()
    const notify = (sessionID: string, id?: string) => {
      if (disposed) return
      if (id) {
        const key = `${sessionID}:${id}`
        if (seen.has(key)) return
        seen.add(key)
        if (seen.size > 1024) seen.delete(seen.values().next().value!)
      }
      diagnostics.completions++
      diagnostics.lastCompletionAt = new Date().toISOString()
      // Never await the host collector from the inference path.
      void activate().then(() => {
        diagnostics.activationSuccesses++
        diagnostics.lastActivationError = null
      }).catch(error => {
        diagnostics.activationFailures++
        diagnostics.lastActivationError = error instanceof Error ? error.message : "Usage server unavailable"
      })
    }
    const http = await context.session.hook("http.response", event => {
      diagnostics.httpResponses++
      if (event.request.method !== "POST") return
      const original = event.response
      event.response = observeResponse(event.response, id => notify(event.sessionID, id), event.request.signal)
      diagnostics.lastHttp = {
        method: event.request.method, status: original.status,
        contentType: (original.headers.get("content-type") ?? "").split(";")[0].slice(0, 80),
        signalAborted: event.request.signal.aborted, observed: original !== event.response,
      }
    })
    const websocket = await context.session.hook("experimental.ws.receive", event => {
      diagnostics.websocketFrames++
      try {
        const completion = completedResponse(JSON.parse(event.frame))
        if (completion) notify(event.sessionID, completion.id)
      } catch {
        // Malformed or non-JSON frames remain the provider driver's concern.
      }
    })
    return async () => {
      disposed = true
      await http.dispose()
      await websocket.dispose()
      await status.dispose()
    }
  },
})

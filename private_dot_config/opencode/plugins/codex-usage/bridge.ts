import net from "node:net"

export function usageSocket(): string {
  const runtime = process.env.XDG_RUNTIME_DIR ?? `/run/user/${process.getuid?.() ?? 1000}`
  return process.env.OPENCODE_CODEX_USAGE_SOCKET ?? `${runtime}/opencode-codex-usage/usage.sock`
}

export function activate(path = usageSocket()): Promise<void> {
  return new Promise((resolve, reject) => {
    const socket = net.createConnection(path)
    let response = ""
    let settled = false
    const finish = (error?: Error) => {
      if (settled) return
      settled = true
      clearTimeout(timeout)
      socket.destroy()
      if (error) reject(error)
      else resolve()
    }
    const timeout = setTimeout(() => finish(new Error("Usage server timed out")), 1500)
    socket.on("connect", () => socket.write('{"action":"activate"}\n'))
    socket.on("data", chunk => {
      response += chunk.toString()
      if (response.length > 4096) return finish(new Error("Invalid usage response"))
      if (!response.includes("\n")) return
      try {
        if (JSON.parse(response.split("\n")[0]).version !== 2) throw new Error("Invalid usage response")
        finish()
      } catch {
        finish(new Error("Invalid usage response"))
      }
    })
    socket.on("error", () => finish(new Error("Usage server unavailable")))
    socket.on("end", () => {
      if (!response.includes("\n")) finish(new Error("Usage server closed"))
    })
    socket.on("close", () => finish(new Error("Usage server closed")))
  })
}

// One client subscription per TUI. Reading state never activates fast mode.
export function watchUsage(
  receive: (snapshot: unknown) => void,
  disconnected: () => void,
  path = usageSocket(),
): () => void {
  let socket: net.Socket | undefined
  let retry: ReturnType<typeof setTimeout> | undefined
  let disposed = false
  const connect = () => {
    if (disposed) return
    const client = net.createConnection(path)
    socket = client
    let buffer = ""
    client.on("connect", () => client.write('{"action":"watch"}\n'))
    client.on("data", chunk => {
      buffer += chunk.toString()
      if (buffer.length > 16384) return client.destroy()
      let end: number
      while ((end = buffer.indexOf("\n")) >= 0) {
        const line = buffer.slice(0, end)
        buffer = buffer.slice(end + 1)
        try {
          const value = JSON.parse(line)
          if (value.version !== 2) return client.destroy()
          receive(value)
        } catch {
          return client.destroy()
        }
      }
    })
    client.on("error", () => {})
    client.on("close", () => {
      if (disposed) return
      disconnected()
      retry = setTimeout(connect, 2000)
    })
  }
  connect()
  return () => {
    disposed = true
    clearTimeout(retry)
    socket?.destroy()
  }
}

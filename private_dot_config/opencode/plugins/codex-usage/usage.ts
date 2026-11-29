function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value)
}

export function formatWindows(windows: unknown): string {
  if (!isRecord(windows)) throw new Error("Usage unavailable")
  const parts = (["5h", "7d"] as const).flatMap(label => {
    const remaining = windows[label]
    if (remaining === undefined) return []
    if (typeof remaining !== "number" || !Number.isInteger(remaining) || remaining < 0 || remaining > 100) {
      throw new Error("Usage unavailable")
    }
    return [`${label} ${remaining}%`]
  })
  if (!parts.length) throw new Error("Usage unavailable")
  return parts.join(" · ")
}

const clock = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Asia/Ho_Chi_Minh", hour: "2-digit", minute: "2-digit", second: "2-digit", hourCycle: "h23",
})

function timestamp(value: unknown): number {
  if (typeof value !== "string" || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{1,3})?Z$/.test(value)) return NaN
  return Date.parse(value)
}

export function usageView(payload: unknown, connected: boolean, now = Date.now()) {
  const view = { time: "—", usage: "Codex unavailable", refreshing: false }
  if (!isRecord(payload) || payload.version !== 2) return view
  const fetched = timestamp(payload.fetchedAt)
  if (Number.isFinite(fetched) && fetched <= now + 30_000) view.time = clock.format(fetched)
  const updated = timestamp(payload.updatedAt)
  const next = timestamp(payload.nextFetchAt)
  // An hour-old result is normal in hourly mode. The next scheduled fetch, not
  // a fixed five-minute age, determines whether the service has fallen behind.
  if (!connected || !Number.isFinite(updated) || updated > now + 30_000
    || !Number.isFinite(next) || now > next + 5 * 60_000 || next > now + 65 * 60_000) return view
  if (payload.refreshing === true) {
    const attempted = timestamp(payload.attemptedAt)
    if (!Number.isFinite(attempted) || now - attempted > 45_000 || attempted > now + 30_000) return view
    view.refreshing = true
  }
  if (payload.status !== "ok" && !view.refreshing) return view
  try {
    if (!Number.isFinite(fetched) || fetched > now + 30_000) throw new Error("No successful fetch")
    view.usage = formatWindows(payload.windows)
  } catch {
    if (view.refreshing) view.usage = "Loading…"
  }
  return view
}

// Keep compact quota visible from 70 terminal columns, independently of the sidebar.
export function footerVisible(terminalWidth: number): boolean {
  return terminalWidth >= 70
}

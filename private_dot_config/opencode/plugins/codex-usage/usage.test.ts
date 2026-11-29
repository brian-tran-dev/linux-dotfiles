import { describe, expect, test } from "bun:test"
import { footerVisible, formatWindows, usageView } from "./usage"

const now = Date.parse("2026-10-23T00:02:03.000Z")
const snapshot = (overrides = {}) => ({
  version: 2, status: "ok", updatedAt: new Date(now).toISOString(),
  fetchedAt: new Date(now).toISOString(), attemptedAt: new Date(now).toISOString(),
  nextFetchAt: new Date(now + 3600_000).toISOString(),
  windows: { "5h": 82, "7d": 41 }, mode: "hourly", fastUntil: null, refreshing: false,
  ...overrides,
})

describe("shared Codex usage view", () => {
  test("fixed window order, weekly-only, and exhausted limits", () => {
    expect(formatWindows({ "7d": 41, "5h": 82 })).toBe("5h 82% · 7d 41%")
    expect(formatWindows({ "7d": 41 })).toBe("7d 41%")
    expect(formatWindows({ "5h": 0, "7d": 100 })).toBe("5h 0% · 7d 100%")
    for (const value of [null, [], {}, { "1h": 80 }]) expect(() => formatWindows(value)).toThrow()
    for (const value of [-1, 101, 41.5, NaN, Infinity, "secret", null, true]) {
      expect(() => formatWindows({ "7d": value })).toThrow()
    }
  })
  test("UTC last-success time is displayed in Ho Chi Minh time", () => {
    expect(usageView(snapshot(), true, now)).toEqual({
      time: "07:02:03", usage: "5h 82% · 7d 41%", refreshing: false,
    })
    expect(usageView(snapshot({ fetchedAt: "2026-10-22T17:00:00Z" }), true, now).time).toBe("00:00:00")
  })
  test("hourly results remain valid until their next deadline plus grace", () => {
    expect(usageView(snapshot(), true, now + 3599_000).usage).toContain("82%")
    expect(usageView(snapshot(), true, now + 3900_001).usage).toBe("Codex unavailable")
    const fast = snapshot({ nextFetchAt: new Date(now + 120_000).toISOString(), mode: "fast" })
    expect(usageView(fast, true, now + 420_001).usage).toBe("Codex unavailable")
  })
  test("refreshing preserves last success/time and exposes spinner state", () => {
    expect(usageView(snapshot({ refreshing: true }), true, now).refreshing).toBe(true)
    expect(usageView(snapshot({ refreshing: true, fetchedAt: null, windows: {} }), true, now)).toEqual({
      time: "—", usage: "Loading…", refreshing: true,
    })
    expect(usageView(snapshot({ refreshing: true }), true, now + 45_001).refreshing).toBe(false)
  })
  test("failed or disconnected service never presents old windows as current", () => {
    expect(usageView(snapshot({ status: "unavailable" }), true, now)).toEqual({
      time: "07:02:03", usage: "Codex unavailable", refreshing: false,
    })
    expect(usageView(snapshot({ refreshing: true }), false, now).refreshing).toBe(false)
    expect(usageView(snapshot(), false, now).usage).toBe("Codex unavailable")
    for (const value of [null, [], {}, snapshot({ version: 1 }), snapshot({ nextFetchAt: "today" }),
      snapshot({ updatedAt: "today" }), snapshot({ fetchedAt: "tomorrow" }),
      snapshot({ nextFetchAt: new Date(now + 66 * 60_000).toISOString() }),
      snapshot({ updatedAt: new Date(now + 30_001).toISOString() }),
    ]) expect(usageView(value, true, now).usage).toBe("Codex unavailable")
  })
  test("only the footer contribution hides on narrow terminals", () => {
    expect(footerVisible(69)).toBe(false)
    expect(footerVisible(70)).toBe(true)
    expect(footerVisible(110)).toBe(true)
    expect(footerVisible(120)).toBe(true)
  })
})

import { afterAll, expect, test } from "bun:test"
import { mkdtemp, rm } from "node:fs/promises"
import net from "node:net"
import { activate, watchUsage } from "./bridge"

const directory = await mkdtemp("/tmp/opencode/codex-bridge-")
afterAll(() => rm(directory, { recursive: true, force: true }))

async function until(predicate: () => boolean) {
  for (let attempt = 0; attempt < 600 && !predicate(); attempt++) await Bun.sleep(5)
  expect(predicate()).toBe(true)
}

test("activation sends only a fixed action; subscription pushes state passively", async () => {
  const path = `${directory}/usage.sock`
  const actions: unknown[] = []
  const peers = new Set<net.Socket>()
  const server = net.createServer(client => {
    peers.add(client)
    client.on("error", () => {})
    client.on("close", () => peers.delete(client))
    client.once("data", bytes => {
      actions.push(JSON.parse(bytes.toString()))
      client.write('{"version":2,"refreshing":false}\n')
    })
  })
  await new Promise<void>(resolve => server.listen(path, resolve))
  let stop = () => {}
  try {
    await activate(path)
    expect(actions).toEqual([{ action: "activate" }])
    const updates: any[] = []
    let disconnected = false
    stop = watchUsage(value => updates.push(value), () => { disconnected = true }, path)
    await until(() => updates.length === 1)
    expect(actions).toEqual([{ action: "activate" }, { action: "watch" }])
    for (const peer of peers) peer.write('{"version":2,"refreshing":true}\n')
    await until(() => updates.at(-1)?.refreshing === true)
    for (const peer of peers) peer.destroy()
    await until(() => disconnected)
    await until(() => updates.length === 3)
    expect(actions).toEqual([{ action: "activate" }, { action: "watch" }, { action: "watch" }])
  } finally {
    stop()
    for (const peer of peers) peer.destroy()
    server.close()
  }
})

test("missing usage service rejects safely", async () => {
  await expect(activate(`${directory}/missing.sock`)).rejects.toThrow("unavailable")
})

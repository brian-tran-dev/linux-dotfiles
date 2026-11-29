import { readFile } from "node:fs/promises"

export type ContainerInfo = { engine: "podman" | "docker"; id: string | null }
type Read = (path: string) => Promise<string | undefined>

function id(value: unknown): string | undefined {
  if (typeof value !== "string") return
  const text = value.trim().toLowerCase()
  return /^(?:[a-f0-9]{12}|[a-f0-9]{64})$/.test(text) ? text : undefined
}

function engine(value: unknown): ContainerInfo["engine"] | undefined {
  return value === "podman" || value === "docker" ? value : undefined
}

async function read(path: string): Promise<string | undefined> {
  try {
    return await readFile(path, "utf8")
  } catch {
    return undefined
  }
}

export async function detectContainer(env: NodeJS.ProcessEnv = process.env, load: Read = read): Promise<ContainerInfo | null> {
  const suppliedEngine = engine(env.OPENCODE_CONTAINER_ENGINE)
  const suppliedID = id(env.OPENCODE_CONTAINER_ID)
  if (suppliedEngine && suppliedID) return { engine: suppliedEngine, id: suppliedID }
  const injected = env.OPENCODE_CONTAINER_ID_FILE ? id(await load(env.OPENCODE_CONTAINER_ID_FILE)) : undefined
  if (suppliedEngine && injected) return { engine: suppliedEngine, id: injected }

  const [podman, docker, self, init] = await Promise.all([
    load("/run/.containerenv"), load("/.dockerenv"), load("/proc/self/cgroup"),
    load("/proc/1/cgroup"),
  ])
  const groups = `${self ?? ""}\n${init ?? ""}`
  // Only recognized runtime paths count; Kubernetes/containerd IDs are not Docker IDs.
  const podmanGroup = groups.match(/(?:^|\/)libpod-([a-f0-9]{64})(?:\.scope)?(?:\s|\/|$)/m)?.[1]
  const dockerGroup = groups.match(/(?:^|\/)docker(?:\/|-)([a-f0-9]{64})(?:\.scope)?(?:\s|\/|$)/m)?.[1]
  const runtime = suppliedEngine
    ?? (podman !== undefined || env.container === "podman" || podmanGroup ? "podman" : undefined)
    ?? (docker !== undefined || dockerGroup ? "docker" : undefined)
  if (!runtime) return null

  // Parse data, never source/evaluate the engine's environment file.
  const podmanID = podman?.match(/^id\s*=\s*["']?([a-f0-9]{64})["']?\s*$/m)?.[1]
  const knownID = suppliedID ?? injected
    ?? (runtime === "podman" ? id(podmanID) ?? id(podmanGroup) : id(dockerGroup))
  if (knownID) return { engine: runtime, id: knownID }

  const mounts = await load("/proc/self/mountinfo")
  const mountID = mounts?.match(runtime === "podman"
    ? /\/overlay-containers\/([a-f0-9]{64})\/userdata\/(?:hostname|hosts|resolv\.conf)(?:\s|$)/
    : /\/docker\/containers\/([a-f0-9]{64})\/(?:hostname|hosts|resolv\.conf)(?:\s|$)/)?.[1]
  return { engine: runtime, id: id(mountID) ?? null }
}

export function containerLabel(value: ContainerInfo | null): string | undefined {
  if (!value) return
  return `Container ${value.engine === "podman" ? "P" : "D"} ${value.id?.slice(0, 12) ?? "unknown"}`
}

import { expect, test } from "bun:test"
import { containerLabel, detectContainer } from "./detect"

const podmanID = "a1".repeat(32)
const dockerID = "b2".repeat(32)
const fixture = (files: Record<string, string> = {}) => async (path: string) => files[path]

test("host with a custom or hexadecimal hostname stays hidden", async () => {
  for (const HOSTNAME of ["workstation", podmanID.slice(0, 12)]) {
    expect(await detectContainer({ HOSTNAME }, fixture())).toBeNull()
  }
  expect(containerLabel(null)).toBeUndefined()
})

test("Podman metadata and authoritative cidfile override other hints", async () => {
  const result = await detectContainer({ OPENCODE_CONTAINER_ENGINE: "podman", OPENCODE_CONTAINER_ID_FILE: "/metadata/id" },
    fixture({ "/run/.containerenv": `engine="podman-5.0"\nid="${dockerID}"\n`, "/metadata/id": `${podmanID}\n` }))
  expect(result).toEqual({ engine: "podman", id: podmanID })
  expect(containerLabel(result)).toBe(`Container P ${podmanID.slice(0, 12)}`)
})

test("Podman containerenv IDs are parsed without executing contents", async () => {
  expect(await detectContainer({}, fixture({ "/run/.containerenv": `id="${podmanID}"\nname="$(touch /never)"` })))
    .toEqual({ engine: "podman", id: podmanID })
})

test("Podman marker wins over a Docker compatibility marker", async () => {
  expect(await detectContainer({}, fixture({ "/run/.containerenv": "", "/.dockerenv": "" })))
    .toEqual({ engine: "podman", id: null })
})

test("Docker and Podman cgroup v1/v2 paths", async () => {
  for (const [path, engine, id] of [
    [`0::/system.slice/libpod-${podmanID}.scope\n`, "podman", podmanID],
    [`12:memory:/docker/${dockerID}\n`, "docker", dockerID],
    [`0::/system.slice/docker-${dockerID}.scope\n`, "docker", dockerID],
  ]) {
    expect(await detectContainer({}, fixture({ "/proc/self/cgroup": path }))).toEqual({ engine, id })
  }
})

test("private cgroup namespace can use hostname mount paths, not hostname values", async () => {
  const result = await detectContainer({ HOSTNAME: "my-custom-hostname" }, fixture({
    "/.dockerenv": "", "/proc/self/cgroup": "0::/\n",
    "/proc/self/mountinfo": `72 30 8:1 /var/lib/docker/containers/${dockerID}/hostname /etc/hostname rw - ext4 /dev/sda1 rw`,
  }))
  expect(result).toEqual({ engine: "docker", id: dockerID })
  expect(containerLabel(result)).toBe(`Container D ${dockerID.slice(0, 12)}`)
})

test("Docker cidfile overrides an unrelated container ID in nested cgroups", async () => {
  expect(await detectContainer({ OPENCODE_CONTAINER_ENGINE: "docker", OPENCODE_CONTAINER_ID_FILE: "/id" }, fixture({
    "/id": dockerID, "/proc/self/cgroup": `0::/docker/${podmanID}`,
  }))).toEqual({ engine: "docker", id: dockerID })
})

test("Kubernetes containerd identifiers are not mislabeled as Docker", async () => {
  expect(await detectContainer({}, fixture({ "/proc/self/cgroup": `0::/kubepods.slice/cri-containerd-${dockerID}.scope` })))
    .toBeNull()
})

test("invalid ID is unknown, never a custom hostname or arbitrary file contents", async () => {
  const result = await detectContainer({ OPENCODE_CONTAINER_ENGINE: "docker", OPENCODE_CONTAINER_ID: "bad\nvalue", HOSTNAME: "secret" }, fixture())
  expect(result).toEqual({ engine: "docker", id: null })
  expect(containerLabel(result)).toBe("Container D unknown")
})

test("explicit engine and ID need no filesystem reads", async () => {
  expect(await detectContainer({ OPENCODE_CONTAINER_ENGINE: "docker", OPENCODE_CONTAINER_ID: dockerID }, async () => {
    throw new Error("No metadata or fallback reads should be needed")
  })).toEqual({ engine: "docker", id: dockerID })
})

test("valid cidfile metadata skips all native fallback files", async () => {
  const reads: string[] = []
  expect(await detectContainer({ OPENCODE_CONTAINER_ENGINE: "podman", OPENCODE_CONTAINER_ID_FILE: "/id" }, async path => {
    reads.push(path)
    return path === "/id" ? `${podmanID}\n` : undefined
  })).toEqual({ engine: "podman", id: podmanID })
  expect(reads).toEqual(["/id"])
})

test("missing or invalid cidfile falls back to native runtime metadata", async () => {
  for (const contents of [undefined, "not-a-container-id"]) {
    expect(await detectContainer({ OPENCODE_CONTAINER_ENGINE: "podman", OPENCODE_CONTAINER_ID_FILE: "/id" },
      async path => path === "/id" ? contents : fixture({ "/run/.containerenv": `id="${podmanID}"` })(path)))
      .toEqual({ engine: "podman", id: podmanID })
  }
})

test("cidfile alone does not misidentify a host as a container", async () => {
  expect(await detectContainer({ OPENCODE_CONTAINER_ID_FILE: "/id" }, fixture({ "/id": dockerID }))).toBeNull()
})

test("native IDs do not need mountinfo", async () => {
  expect(await detectContainer({}, async path => {
    if (path === "/proc/self/mountinfo") throw new Error("Already know the container ID")
    return path === "/run/.containerenv" ? `id="${podmanID}"` : undefined
  })).toEqual({ engine: "podman", id: podmanID })
})

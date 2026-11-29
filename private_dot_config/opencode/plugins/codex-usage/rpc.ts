import { Rpc } from "@opencode/plugin/rpc"

// Operational counters only: never expose prompts, frames, headers, or tokens.
export const ActivityStatus = Rpc.define({
  id: "local.codex-usage",
  methods: { status: {
    input: { type: "object", properties: {}, additionalProperties: false },
    output: { type: "object", properties: {}, additionalProperties: true },
  } },
  events: {},
})

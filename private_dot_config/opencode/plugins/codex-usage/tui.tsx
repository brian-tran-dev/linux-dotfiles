import { Plugin } from "@opencode/plugin/tui"
import { useTerminalDimensions } from "@opentui/solid"
import { Show } from "solid-js"
import { watchUsage } from "./bridge"
import { footerVisible, usageView } from "./usage"

const frames = ["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"]

export default Plugin.define({
  id: "local.codex-usage",
  setup(context) {
    const [state, update] = context.storage.memory("shared-usage-v2", {
      initial: { time: "—", usage: "Codex unavailable", refreshing: false },
    })
    let latest: unknown
    let connected = false
    let disposed = false

    function refresh() {
      if (disposed) return
      const view = usageView(latest, connected)
      update(draft => { Object.assign(draft, view) })
    }
    const stop = watchUsage(snapshot => {
      latest = snapshot
      connected = true
      refresh()
    }, () => {
      connected = false
      refresh()
    })

    const UsageLine = () => (
      <box flexDirection="row" gap={1} flexShrink={0}>
        <text fg={context.theme.text.muted} wrapMode="none">{state.usage}</text>
        <Show when={state.refreshing}>
          <spinner color={context.theme.text.muted} frames={frames} interval={80} />
        </Show>
      </box>
    )

    const removeSidebar = context.ui.slot({
      prepend: "sidebar.content",
      render: () => (
        <box flexDirection="column">
          <text fg={context.theme.text.base}>Codex Usage ({state.time})</text>
          <UsageLine />
        </box>
      ),
    })
    const removeFooter = context.ui.slot({
      // The built-in context usage and command hints follow the file slot.
      after: "prompt.footer.file",
      render: props => {
        const dimensions = useTerminalDimensions()
        return (
          <Show when={props.mode === "normal" && footerVisible(dimensions().width)}>
            <UsageLine />
          </Show>
        )
      },
    })
    context.keymap.layer(() => ({
      commands: [{
        id: "local.codex-usage.refresh",
        title: "Read shared Codex usage",
        group: "Codex",
        palette: true,
        slash: { name: "codex-usage" },
        run: refresh,
      }],
    }))
    // This only checks freshness locally. It never polls quota or renews a lease.
    const timer = setInterval(refresh, 1000)
    refresh()

    return () => {
      disposed = true
      clearInterval(timer)
      stop()
      removeSidebar()
      removeFooter()
    }
  },
})

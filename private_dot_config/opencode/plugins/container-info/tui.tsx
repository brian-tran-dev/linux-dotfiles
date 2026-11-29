import { Plugin } from "@opencode/plugin/tui"
import { containerLabel, detectContainer } from "./detect"

export default Plugin.define({
  id: "local.container-info",
  async setup(context) {
    const label = containerLabel(await detectContainer())
    if (!label) return
    return context.ui.slot({
      prepend: "sidebar.content",
      render: () => <text fg={context.theme.text.base} wrapMode="none">{label}</text>,
    })
  },
})

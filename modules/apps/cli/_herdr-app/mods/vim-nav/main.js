import { View, div } from "gpui-kit";
import { panes, focused, run, nextCommand } from "herdr";

const keys = { left: "ctrl-h", down: "ctrl-j", up: "ctrl-k", right: "ctrl-l" };

export default class VimNav extends View {
  init(_props, cx) {
    cx.spawn(async () => {
      for (;;) {
        const dir = (await nextCommand()).replace(/^.*\./, "");
        if (!keys[dir]) continue;
        const pane = focused()?.pane;
        if (panes().find((p) => p.pane === pane)?.program?.key === "nvim") run("terminal.send_key", { keys: keys[dir] });
        else run("pane.go", { direction: dir });
      }
    });
  }

  render() {
    return div();
  }
}

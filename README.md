# rex-tabnum

Number Rex tabs from zero and keep their labels in sync with the focused
terminal's title. Events run in rexpack's shared event runner; Hammerspoon and a
separate watcher are not required.

## Configure

Requires Rex and a version of [rexpack](https://github.com/tenfyzhong/rexpack)
that supports the `events` plugin callback. Save [the plugin spec](examples/rex-tabnum.lua)
as `~/.config/rex/plugins/rex-tabnum.lua`:

```lua
return {
    "tenfyzhong/rex-tabnum",
    lazy = true,
    events = function()
        require("rex-tabnum").start(rex)
    end,
}
```

## Behavior

- Number each local session independently in tab order: `0. Title`, `1. Title`.
- Number existing tabs on startup and follow creation, closure, reorder, pane
  focus, label edits, terminal title changes, and foreground process changes.
- Use the focused terminal's title when the foreground program set it. When
  the title is empty or belongs to an earlier program, use the current program
  name. For example, logging out of SSH switches the label back to the local shell.
- If Rex cannot identify the title owner or foreground process, keep using a
  nonempty terminal title. If neither a title nor a process name is available,
  retain the label body. The leading `digits. ` in a fallback label is reserved
  for the index; digits in a program's own title are preserved.
- Show Codex's leading spinner as a fixed `[Running]` prefix in the tab label.
  Rex continues to show its activity indicator at the end of the tab.
- Limit the complete label to 128 bytes without splitting UTF-8 characters.
- Coalesce event bursts into one 100 ms timer per session without postponing
  continuously changing titles. Skip unchanged labels to prevent rename loops.
- Ignore sessions/windows deleted during synchronization; surface other errors.

The plugin has no idle polling. Only local sessions are covered, not remote hosts.

On macOS, Rex draws the pane header. Enable **Prefer generated titles** in
**Settings → Terminal → Titles** to show the foreground program and its directory
in the pane header.

## Migrate from standalone scripts

Remove `require("rexwatcher")` from Hammerspoon's `init.lua` and reload
Hammerspoon to stop its existing listener. Then enable the spec above and reload
Rex. Verify tab numbering works and the old `watch_tab_numbers.lua` process
has exited before removing the old `tab_numbers.lua`, `watch_tab_numbers.lua`,
`hammerspoon_rex.lua`, and Hammerspoon's `rexwatcher.lua`.

## Tests

```sh
make test-deps
make test
```

LuaUnit tests run with LuaJIT/Lua 5.1 and mock the Rex API. CI runs these tests.
For acceptance against a running Rex with this plugin already configured:

```sh
REX_BIN=/absolute/path/to/rex make integration
```

The opt-in Python tests create and clean up their own sessions, verify tab
numbering and title recovery after a foreground process exits, and reload the
actual Rex configuration. They do not edit the configuration or close existing
sessions. Reorder, focused-pane changes, UTF-8 truncation, event coalescing, and
deletion races have unit coverage.

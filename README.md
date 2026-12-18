<p align="center">
  <img src="Resources/icon.png" width="128" height="128" alt="embedding-atlas-mcp icon: clusters of dots joined by thin links, like a constellation, on deep navy to violet">
</p>

# embedding-atlas-mcp

A local MCP server, written in Swift, that connects Claude to the MCP server Apple's [Embedding Atlas](https://apple.github.io/embedding-atlas) provides for a running view. It adds no tools of its own to a view: it lists the view's tools and passes calls to them through, sorted into three doors by effect, so that each is a permission switch in Claude. It ships as a Claude extension.

A second part, `plugin/`, is a plugin of three skills about Embedding Atlas: how to build a view, export a site and read what a map shows. Neither part installs Embedding Atlas, and neither decides where it runs.

Not affiliated with or endorsed by Apple Inc.

## Tools

| Tool | Effect | What it does |
|---|---|---|
| `atlas_status` | read | Checks whether an Embedding Atlas view answers on this Mac at 127.0.0.1, and what state it is in. Sends the view two requests that change nothing: its metadata file, and a listing of its tools, to learn whether a browser tab is connected. |
| `atlas_list_tools` | read | Lists the tools the running view offers itself (data schema, read-only SQL, charts, layouts, column styles, app state, screenshots), or reads one of them whole with name. Asks the view for its tool list, which the view answers from the browser tab that has it open. |
| `atlas_call` | read | Calls one of the view's own tools that only reads (schema, read-only SQL, chart and layout specs, app state, screenshots) in the browser tab the view relays to, and returns what it answers. Changes nothing in the view. First checks that the port answers as an Embedding Atlas view. |
| `atlas_update` | update | Calls one of the view's own tools that creates or changes what the view shows (a chart, a layout, the order of the layouts, the current layout, a column style) in the browser tab the view relays to, which may be the person's own screen. Setting a spec, a state, a style or an order replaces the earlier one, and the view keeps no history. First checks that the port answers as an Embedding Atlas view. |
| `atlas_delete` | delete | Calls one of the view's own tools that removes or clears something (a chart, a layout, a chart's state) in the browser tab the view relays to, which may be the person's own screen. This server cannot undo it, and the view keeps no history. Before sending the call it reads the object's present name from the view's own list tool (chart_list or layout_list), given the arguments of the call that the list tool takes and list_arguments, and after a removal it reads the list again to say whether the object is still there; a clear is not read back. |

The view's own tools run inside a browser tab that has the view open. With no tab there is nothing to call, with several the view relays to the last one opened, and a tab in the background stalls on queries and screenshots. An exported site has no MCP endpoint. A view must have been started with the command line tool's MCP option.

`atlas_delete` needs `expected_name` and `confirm=true`. Before it sends anything it reads the object's present name from the view's own list tool and refuses a name that differs. Which of the view's tools read, change or remove is decided by the words in their names, because the view declares nothing else; an unrecognised tool counts as a change.

Results are bounded and say in their first lines what they left out. Plain text comes in windows (`character_offset`, `max_characters`), JSON is returned whole or refused with its size, and a screenshot is scaled to fit and at most one image comes back.

## What it can reach

The server runs inside the macOS App Sandbox, with the entitlements in `Resources/entitlements.plist`.

- It makes outgoing network connections to `127.0.0.1` on the port of the view, and nowhere else. The sandbox cannot restrict a connection to one address, so the code holds that property and `LoopbackTests` pins it.
- It opens no other file than its log folder. It sends no Apple event and opens no app.
- macOS asks for no permission: nothing it reaches is protected.

## Log

Every call is logged to `~/Library/Logs/codes.eneko.mcp/embedding-atlas-mcp-<date>.jsonl`, one JSON object a line, readable by your account only and kept for 90 days. A line holds the time, the server and its version, the tool, its effect, the kind of object, the name of each view tool called (or, for a removal, the name and identifier of the chart or layout) with the address of the view, how many there were, the outcome, the kind of error and the duration. A removal is written once before it acts and once after. It never holds a result, a query, a row or the value of an argument.

## Install

### Requirements

- macOS 26 or later on Apple silicon.
- Swift 6 or later (Xcode ships it).
- A view served by the `embedding-atlas` command line tool with its MCP option, reachable on this Mac at `127.0.0.1`.

### Build and install

Releases on GitHub carry the source only, so you build the package yourself. With Xcode or its command line tools installed, run `./scripts/pack.sh` from the repository folder. It builds the release binary for Apple silicon, signs it with the entitlements in `Resources/entitlements.plist`, checks the sandbox and the tools, and writes `dist/embedding-atlas-mcp.mcpb`. Open that file with Claude Desktop: double-click it, or choose Settings › Extensions › Advanced settings › Install Extension. Installing does not restart a running server: quit Claude Desktop completely and reopen it.

Unless `MCPB_SIGN_IDENTITY` names a certificate of your own, the script signs ad hoc, which carries no designated requirement.

The icon in `Resources/icon.icon` is drawn for this server with Icon Composer, and `Resources/icon.png` is its render.

To add the skills, zip the contents of `plugin/` as `dist/embedding-atlas-skills.zip` and upload it in Customize › Plugins.

### Development

```bash
swift build --build-tests
swift test
```

The tests run against views held in memory and against a socket on the loopback address of the test process, and serve invented data only. See `CLAUDE.md` for the rules.

## Known limits

- **Run with a real view: nothing.** No Embedding Atlas view was started, so the shapes of the view's tool lists, results and list tools are those the code assumes and its tests invent.
- **Removal depends on the view's list tools.** `atlas_delete` finds the present name in the result of `<family>_list` (`chart_list`, `layout_list`) by an object that holds the identifier and a `name` or `title`. A view whose list has another shape makes the call fail before anything is sent, and the error says so.
- **Not run: the installed extension in Claude Desktop**, and the permission switches of the five tools.
- **The sandbox cannot narrow the network entitlement.** Loopback only is held by code and by tests, not by macOS.
- **Only `atlas_status` answers without a browser tab being open and answering.**
- **No SQL without a tab:** the view's query tool runs in the page. The view's own SQL endpoint, which also accepts writes, is never used.
- **A view not reachable on `127.0.0.1` is out of reach by design.**
- **A JSON result longer than the standard's limit is refused**, and for a change it says the change was made.
- **A tool the view adds later** is sorted by its name's words; one that reads under a verb this server does not know is treated as a change until the verb is added.

## Licence

MIT.

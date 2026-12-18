# CLAUDE.md

## Data rule

A view holds somebody's dataset. Everything this server relays is that data: rows, column names, chart specs, a picture of the screen.

Tests run against fakes: `FakeView` and `ChartView`, in-memory views with invented answers, and `LoopbackServer`, a socket on 127.0.0.1 inside the test process that serves invented bytes. Never a real view.

Trying the server against a live view is the owner's call. Ask in chat as an explicit choice, saying which view, which tools you will call and what they return. A view of invented data that you started yourself needs no question. A yes covers that run only.

`atlas_update` and `atlas_delete` change what a view shows, in a browser tab that may be the owner's own screen. Never call them on a view you did not start.

## What this is

- A Swift 6 stdio server over Foundation that reaches the MCP server Embedding Atlas provides for a running view, at `127.0.0.1` only, and passes that view's own tools through. It has no third-party dependency, no user configuration and no file access apart from its log.
- `plugin/` holds three skills about using Embedding Atlas. They say nothing about where the tool runs, and they register no MCP server.
- A URL entry in a plugin is a remote connector in Claude Desktop and cannot reach a view on this Mac. That is why this is a local server.

## Facts easy to get wrong

- Embedding Atlas answers MCP calls from the browser page: `/mcp` relays over a websocket to the last tab that opened the view. No tab is HTTP 503, a tab that does not answer in time is HTTP 408.
- A background tab stalls on queries and screenshots and still answers light calls.
- The view's endpoint speaks an old revision of the protocol and answers a notification and `ping` with an error body. This server never forwards the client's handshake: it sends only `tools/list` and `tools/call`.
- The view's SQL endpoint (`/data/query`) executes writes. This server never calls it.
- The view's `tools/list` carries no annotation that marks a tool as reading, changing or removing. `ViewToolPolicy` decides by the words in the name: a removing word wins, then a changing word, then a reading word, and a name with none of them is a change. A new view tool that reads but uses a verb outside `ViewToolPolicy.changing` is sorted as a change until its verb is added to the right set.

## Three doors, split by effect

- `atlas_call` runs the view's tools that only read, `atlas_update` those that create or change, `atlas_delete` those that remove or clear. Each refuses a tool that belongs to another door and names that door.
- `atlas_delete` reads the object's present name before it sends anything: it asks the view's `<family>_list` tool, with only the arguments that tool's own schema lists, and finds the object whose field holds the identifier given in `arguments`. It then compares `expected_name`, sends the call, and reads the list again to say whether the object is gone. The shape of the view's list result is assumed (objects with `name` or `title` and the identifier in a field); when it does not hold, the call fails before anything is sent.
- Every call to a tool or an update first asks `/data/metadata.json` and requires the shape of a view (`props`, and `mcp` for a live one), so no tool call is ever posted to whatever else listens on a port.

## Results of the view's tools

- Plain text is windowed with `character_offset` and `max_characters`, which are this server's and never forwarded. JSON text is returned whole up to `ToolCatalog.longestStructuredResult` or refused, never cut.
- `atlas_update` and `atlas_delete` have no `character_offset`: a second call would repeat the change.
- `LoopbackConnection` reads at most `ToolCatalog.longestViewReply` bytes of one reply; a longer one is refused unread.
- An image is limited to one per call, to `longestImageSide` pixels and `largestImageBytes` bytes, through ImageIO, and its type is the one its bytes have.
- `AtlasTools.callDeadline` bounds a whole call and sits inside `ToolStandard.timeLimit`; `BoundsTests` holds the nesting.

## Architecture

- `ViewConnection` is the only door to a view. It takes a port and a `ViewPath`, one of two fixed paths, never a host. `LoopbackConnection` implements it over HTTP to `127.0.0.1`; tests implement it with `FakeView`.
- The sandbox cannot narrow `network.client` to one address, so `LoopbackTests` pins the property in code: the URL it builds, the two fixed paths, no tool argument that names a host, no network API outside `ViewConnection.swift`, and a real socket on the loopback address that proves a redirect is not followed.
- Apple silicon only: `scripts/pack.sh` builds for arm64 alone and fails if the binary holds any other architecture.

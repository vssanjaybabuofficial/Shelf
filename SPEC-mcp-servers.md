# Spec Delta: MCP Servers and Voice through MCP

Status: implemented

## Objective
Let readers plug **MCP servers** into Shelf, so the Reading Companion can use external tools and voice can come from any server the user prefers. Examples of voice servers are ElevenLabs text-to-speech and a local Whisper transcription server. The user decided:
- Both **local (stdio)** and **remote (Streamable HTTP)** servers are supported.
- Voice works **only through MCP servers**. There is no built-in speech recognition or speech output.
- The MCP client is **written in-house**, with no third-party package.

## Current Behavior
See [SPEC.md](SPEC.md), V1.1:
- The companion uses only the on-device model and has no tools.
- Shelf never touches the network.
- Settings has a single "Page Turning" form.

## New Behavior
1. **Settings → MCP Servers.**
   - Add, edit, remove, enable and disable servers.
   - A server is either a **Local command** (command, arguments, environment variables) or a **Remote URL** (Streamable HTTP endpoint and optional headers).
   - **Paste JSON config…** imports the standard `{"mcpServers": {…}}` block.
   - **Test Connection** lists the server's tools, or shows the error and the last lines of stderr.
   - Environment and header values marked **secret** are stored in the Keychain, never in the config file.
   - Remote servers show a warning that text sent to them, including book passages, leaves the Mac.
2. **Config storage:** `~/Library/Application Support/Shelf/mcp-servers.json`. No SwiftData change.
3. **Local servers** are started through the user's login shell, so `npx` and `uvx` resolve. They talk newline-delimited JSON-RPC over stdin/stdout. Every server process is stopped when Shelf quits.
4. **Companion tools** (macOS 26 or later):
   - The Ask chat can call tools from enabled servers marked "Use with Companion". At most 8 tools are offered, because of the on-device context window.
   - "Ask before each tool call" defaults to on. The chat shows an approval card with Allow Once, Always Allow (for that server, until quit) and Deny.
   - Answers list the tools they used.
5. **Settings → Voice** (macOS 15 or later; Apple Intelligence not required):
   - Choose a **Read aloud** tool and a **Dictate** tool from the connected servers.
   - The text argument and the audio argument are detected automatically and can be overridden.
   - Audio is passed either as a file path or as base64.
6. **Read aloud:** a speaker button on each companion answer sends the text to the read-aloud tool.
   - If the result contains MCP `audio` content, it plays.
   - If the result names an existing audio file, that plays.
   - Otherwise the tool's text is shown.
   - Playback can be stopped.
7. **Dictate:** a mic button in the question field records 16 kHz mono WAV and sends it to the dictation tool. The transcript is placed in the field for review, and the temp recording is deleted.

## Success Criteria
- A local server added from pasted JSON connects, and Test Connection lists its tools.
- A remote server with a bearer header connects, and the session id is kept across requests.
- No secret value appears in `mcp-servers.json`.
- With approval required, a companion tool call waits for the user. Deny returns a refusal to the model, and nothing is sent.
- The read-aloud tool's audio plays. A dictation tool's transcript lands in the question field.
- Quitting Shelf leaves no server process running.
- With no servers configured, Shelf makes no network requests and behaves exactly as V1.1.
- Unit tests cover:
  - the JSON-RPC client (handshake, pagination, results, errors, timeout)
  - SSE parsing
  - stdio framing
  - the HTTP transport
  - the config store and importer
  - JSON Schema conversion
  - voice argument detection
- All existing tests stay green, with zero warnings.

## Boundaries
- **Never** (replaces the network rule): upload or sync anything over the network, *except* to remote MCP servers the user explicitly adds and enables. Nothing is sent by default, there is no telemetry, and secrets live in the Keychain.
- The companion's language model stays on-device. MCP adds tools, not models.
- No third-party packages: the MCP client is in-house.
- No App Sandbox change. Info.plist gains only a microphone usage description.

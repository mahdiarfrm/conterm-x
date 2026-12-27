# AI agents

Tabs show when Claude Code, Codex, Gemini CLI or opencode is working or needs
you, also for sessions without a window. Their integrations are in Settings ›
Agents.

## Agents in a terminal

To let agents use it, turn on **Let agents use terminals** in Settings →
Agents, or run `cx skill --install`. Claude Code and Codex sessions that start
in Conterm X then know the commands: ask for "a split with the tests running" or
"what does the other pane say". It adds a skill named `cx` and a `SessionStart`
hook to their settings; the hook does nothing in other terminals. Codex runs it
once you trust it under `/hooks`.

## Apps that speak MCP

An agent in a terminal runs `cx` itself. An app that can't, such as Claude
Desktop, gets the same through `cx mcp`, a server for the Model Context
Protocol on standard input and output:

```json
{ "mcpServers": { "conterm-x": { "command": "/Applications/ContermX.app/Contents/Helpers/cx", "args": ["mcp"] } } }
```

It can open panes, run commands, read what they print, type and press keys,
wait, and close panes, here and on machines with Conterm X. That is as much as
you can do in a terminal, so add it only to apps you trust with one;
`"args": ["mcp", "--read-only"]` leaves out everything but looking.

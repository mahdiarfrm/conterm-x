# A list of what there is to do

⇧⌘L opens To Do beside the pane: a list for the folder you are in. Write down what
comes to mind while an agent works, and let it go through the list by itself, one
thing at a time. Pressed again, ⇧⌘L goes back to the pane. It is also in Tools ›
To Do and in the command palette.

A git repository has one list, wherever you are in it, and its worktrees share it.
Any other folder has its own, or that of a folder above it which has one. The list
is kept on the machine the folder is on, also when the block is closed, the app has
quit or the machine has restarted.

## Write something down

Type at the bottom and press Return. With ⇧Return the text goes on in a new line;
the first line is what the list shows. Paste a picture or drop files there, and
they go with what you write next. What isn't in the folder is copied, so a
screenshot can be thrown away.

Without opening the list, type several words in the command palette and choose
**Add “…” to To Do**, or in a shell:

```sh
cx todo add Round the total to whole cents
cx todo list
```

| | |
| --- | --- |
| Go into the list, and back to the field | ↑ and ↓, or Esc |
| Edit it, answer it, go to its agent, or see what was changed for it | Return, or two clicks |
| Tick it off | click its circle |
| Send it to the agent now | ⌘Return |
| Do it first | ⌘↑ |
| Take it off the list, and put it back | ⌘⌫ and ⌘Z |
| See all of its text and its files | Space |

## Let an agent do them

**Give to Claude** hands the first one to the agent that works in the folder, and the
next one when that is done. The agent is told how to say that it is done, or that
it has a question, so there is nothing to set up. If several agents work there, it
is the one in the same tab.

It gets nothing while it works or asks something, or while you have typed something
at its prompt that you didn't send. With [Checks](checks.md) open it gets nothing until
those have run, and nothing while they fail. It stops with **Pause**, when the list is closed,
or when the agent ends. Several agents can work on one list; no two get the same.

What an agent is on is under one of these:

| | |
| --- | --- |
| Needs You | it has a question, or it stopped without a word on whether it is done. A question comes as a notification too, and the agent goes on with the next one. Your answer puts it first again |
| On It | it is being done |
| Next | it waits |
| Done | with what the agent says it did, and how many lines were added and removed meanwhile |

Return on something that is done opens [Review](agent-status.md#review-what-an-agent-changed)
with what was changed from the time it was given to the agent until it was done. That is
everything that changed in the repository in that time, also by you or another agent. To
know it, Conterm X keeps the state of the files at both moments beside the list; your
repository isn't touched. New files of more than 1 MB and changed ones of more than 8 MB
are left out, and so are new files if there are more than 500.

## From the agent

An agent with the [skill](agents.md) knows the list. Tell it “put it on the list”
or “go through the list”. These are its commands:

```sh
cx todo next                            # takes the next one, and says what to do
cx todo done 3 'Rounds in Money.swift'
cx todo ask 3 'Up, or to even?'
```

Take a list along with a script: `cx todo list all --json`. All commands are in the
[reference](commands.md#cx-todo).

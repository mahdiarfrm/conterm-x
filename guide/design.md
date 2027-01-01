# Why the window looks as it does

Each part of the window is there to answer a question. This page names the
question, where the answer is, and why it is there and not elsewhere. A part that
answers none doesn't belong in the window.

## Two kinds of parts

**The frame** is the tab bar or the sidebar. It answers three questions, the same
for everything that runs: where am I, who needs me, and how do I get somewhere
else.

**A pane** owns what is in it: its name, what it is doing, and its buttons. A
terminal is one type of [block](blocks.md) and a list of files is another. The
frame treats them alike, so a new type of block needs no new place in the window.

## The frame

| Part | The question | Why it is like this |
| --- | --- | --- |
| Session or machine, at the left of the bar | Where am I? | You read it first and seldom change it. Its menu holds what concerns the whole session |
| Tabs | What am I working on? | Named by the work: an agent's task, or else the folder. The machine is in the tooltip, as most tabs of a window are on the same one |
| A mark on a tab | Who works in it? | The agent open in it, and whether it works |
| The glow around a tab or the session's name | Where did that sound come from? | It is there from the moment something is said until you look at the pane, and only at the place that leads to it. An agent you have looked at and left waiting is counted at the bell |
| Numbers on tabs | Which key goes there? | Only while you hold ⌘, which is when you ask |
| The bell, ⌘K | How do I get somewhere else? | The same two buttons in both layouts, so your hand finds them after a change |
| All Tabs, beside the traffic lights | What do my tabs show? | A button of its own, as it lays the tabs out where the others open something over them. It is where the tabs begin, before the machine they are on |
| The layout button | Where are my tabs? | It shows the other layout, and goes there. Settings can hide it |
| The number at the bell | Who needs me? | It counts agents that wait in every session and on every connected machine, and nothing else. Agents at work are no reason to look |
| The sidebar | What is there, and where? | One tree: machine, session, tab. The same names in the same order as in the switcher |

## An agent's question

An agent that waits stands still until you answer, so its question goes to where
you are: into the sidebar, into Needs You and to the top of ⌘K. The card shows what
it asks and what about, because an answer without that is a guess. The answers are
the agent's own, in its words.

The card doesn't appear for the tab in front of you. The question is on the
screen there already.

[Answer from anywhere](agent-status.md#answer-from-anywhere) tells how an answer is
confirmed.

## A pane

| Part | The question | Why it is like this |
| --- | --- | --- |
| The pill at the top | Which pane is this, and what goes on in it? | One pill in one place, in the middle, clear of the first words of the text. Its buttons come when you point at it |
| One thing at a time | What matters now? | A lost connection goes before a question, a question before a failure, and that before work that goes on |
| Words beside the figure | What is it doing? | A shape or a colour alone doesn't say it |
| Nothing for the first two seconds | | Most commands are over by then, and a pill that flickers says nothing |
| The amber border | Which pane needs me? | You see it without reading, at the edge of your view |

## ⌘K

Before you type, it answers "where do I go now": agents that wait, then sessions
that run, then every command. What you use most is in a row above, where the
keyboard starts, so Return alone often does it.

## Colour, shape and movement

- **Colour is a message.** Amber: something waits for you. Red: something failed,
  or a button ends something. Everything else is black, white and grey, so those
  two stand out. Tab groups have the colours you give them.
- **Glass is for what floats** above your work, such as the bar, a panel or a pill.
  Text you work with stands on a solid ground, unless you choose otherwise.
- **Movement shows where something came from or that it runs.** What runs has
  a small solid figure that does what the work does. A turning sphere of dots is an
  agent. All else is a cube of blocks: they fly together where something is built,
  cross over to a second cube while files are copied, turn in layers on the way to
  another machine, rise and sink while something loads, and land from above in an
  update or an installation. They are ticked off one by one in a test, part and come
  together for git, and send out rings for a server. A light goes through the cube floor by floor for a search, and from block
  to block for a command. Movement stops when hidden, and gives way to Reduce Motion
  in macOS.

## Sounds

What you do makes a short sound, and one action makes one sound. All of them are
notes of the same five-note scale, so two that meet go together. An error is the
only one out of tune.

| It sounds like | For |
| --- | --- |
| Felt | tabs, the clipboard, a choice in the palette, and news: a command that is done, a copy that has arrived, an agent that needs you |
| Wood | panes and lists |
| Two low felt notes | sessions: the switcher, and arriving in another one |
| Air | what opens and closes, All Tabs too, a file on its way, and another folder in the shell |

Each tab in the row has a note of its own, the first the lowest, and so has each
pane of a tab. So you hear how far along you went. A new one is led to its note,
and a closed one is damped.

The app makes no sound while another one is in front, except for
[notifications](agent-status.md#notifications-and-sounds). Settings › General turns
the sounds down or off.

## Closing

Closing a window or quitting ends no shell, so nothing is asked: nothing is lost.
⌘W closes a pane and does end its shell. You have ten seconds to
[undo it](window.md#closing-a-window), and if something still runs there you are
asked first. In a session's last tab you are always asked, as the session ends with
it: it falls away, and the one you left last comes forward from behind. The question
says what ends and what comes.

# Pages and documents

⇧⌘B opens a browser beside the pane. It is for what you are building: the page of a
server that runs on the machine, or a document that is being written. An agent in the
pane can open it too, read the page, click through it and see what it wrote to its
console. Pressed again, ⇧⌘B goes back to the pane. It is also in Tools › Browser and in
the command palette.

If one server was started in the folder of the pane, its page is shown at once.
Otherwise the servers on the machine are listed, those started in a folder first, each
with a picture of its page as you last saw it, and below them the pages you were at last
from this folder. A ⌘-click on a `localhost` address in a terminal opens it here as well,
in an ssh session too, where it is the page of that machine. With ⇧⌘ it opens in your usual
browser; to have that always, turn off *Local Pages Beside the Terminal* in Settings ›
Terminal. In a shell:

```sh
cx browser 5173                 # a port of this machine
cx browser example.com/docs
cx browser README.md            # a file
```

A page that isn't there yet is shown as soon as its server answers. When the server
stops the page stays, and it is loaded again once the server is back.

## The bar

| | |
| --- | --- |
| Type an address, a port, the path of a file, or words to look for on the web | click the address, or ⌘L. Servers and recent pages are listed below it: ↑ and ↓ choose one, ↩ opens it |
| Back and forward | the arrows, or ⌘[ and ⌘]. Before the first page is the list of servers |
| Reload | the arrow in the address, or ⌘R |
| Find on the page | ⌘F, then ↩ for the next and ⇧↩ for the one before |
| Larger, smaller, as it was | ⌘+, ⌘− and ⌘0 |
| Another screen, light or dark | the screen; see [Screens](#screens) |
| Say something about a part of the page | the pointer, or ⇧⌘C; see [Point at what should change](#point-at-what-should-change) |
| Developer tools: elements, console, requests, storage | ⋯, or ⌥⌘I |
| Reload without what was kept of it | ⋯, or ⌥⌘R |
| Copy the address or a picture of the page, save it as PDF, clear its cookies and data, open it in your own browser | ⋯ |

The bar takes the colour of the page. Words that are no address are looked for with
DuckDuckGo, and only when you choose that.

When something goes wrong on the page, a number appears beside the address: errors of
its scripts, and requests that failed. Click it for the page's console.

A link that wants a window of its own opens in the same pane. A small window, such as one to
sign in with another account, stands over the page with its address above it, and the page
hears from it as it would in any browser. One that nobody clicked for isn't opened. What is loaded
down goes to your Downloads folder, and you are asked the first time a site wants that. An
agent can't agree to it for you. A link to another app isn't followed, other than one to write or to call
somebody, and a page can't fill the screen or use the camera and the microphone. It can put something
in the clipboard only when you click in it yourself, not when an agent does.

## Point at what should change

Press ⇧⌘C and move over the page: the part under the pointer is outlined, with its name
and size. Click it, write what should change and press ↩. Draw a frame to mean several
parts at once. ↑ takes the part around the one that is outlined and ↓ goes back in, the
page still scrolls, and esc ends it. The page itself hears nothing of the clicks.

Each note stays at its part with a number. Click the number to read it, write it anew or
take it away. *Send Notes to Claude* gives all of them to the agent beside the browser, or
else to one that works in the same folder, as one message. It has for each note:

- what you wrote, and what the part is: its kind, its words, a CSS selector, its size and
  its main styles
- the component and the file and line it was made in, where the page tells. Pages of React,
  Vue, Svelte and Angular do while they are developed. A file is only named if it is there
- a picture of it, as a file in the temporary folder that only you can read

An agent that has asked something gets none until you have answered it; the notes stay
until then. Without an agent the button copies them instead. An agent can read those you
haven't sent with `cx browser notes`.

## Screens

The screen in the bar lays the page out as a phone, a tablet, a laptop or a desktop has it,
made smaller where the pane has less room. Drag its edges for any other size, and turn it
from the same menu. *Phone, Tablet and Laptop Side by Side* shows the page on a phone, a tablet and a laptop at once:
they go to the same place and scroll together, and a link that you click in one is followed by
all. Fill in forms on the laptop: the other two only follow.

*Light* and *Dark* tell the page what the system is. Without them it is told what the theme
of the app is. All this changes the size and the appearance only: the page still sees the same browser.

## Documents

HTML, Markdown, PDF, pictures and text are shown as pages. Each is loaded again
when its file changes, and stays where you have scrolled to. Links from one document to
another work. Any other file is shown as the preview in [Files](files.md#the-preview)
shows it.

A document can load the pictures and styles beside it and run its scripts, but the
scripts can't read other files. What is written in Markdown runs no scripts at all.

## Let an agent use it

An agent that runs in a pane knows the browser if you have installed the
[skill](agents.md#let-agents-use-terminals). "Show me the page", "does the form work?" or "look at it on a
phone" is enough. An app that can't run commands uses the same through
[MCP](mcp.md#pages).

You see all of it happen: a pointer goes to what the agent clicks on or fills in, with a line
around it for a moment, and the page says that an agent uses it. *Take Over* there stops
it: the agent is told that you have the page now, and can't click or write until you let it
go on.
The keyboard stays where it is, also when the page asks something in a dialog, and a page
in a tab you aren't looking at can be used too.

What a page says comes as text, with a number for each part that can be used:

```sh
$ cx browser 5173
$ cx browser read
Tidepool — http://localhost:5173/
# Follow a station
[e1 field "Email" (email)] [e2 field "Station"] [e3 button "Follow"]
$ cx browser act '[{"do": "fill", "part": "e1", "text": "ada@example.com"},
                   {"do": "click", "part": "Follow"}]'
! failed: POST http://localhost:5173/api/follow gave 500
+ That did not work. Try again.
```

What is done gives only what changed on the page, and what went wrong.

| Method | |
| --- | --- |
| `read [PART]` | what the page says, or a part of it |
| `click PART`, `fill PART TEXT`, `press KEY`, `scroll [PART]` | uses the page. `fill` also chooses from a list, and with `enter` it presses Return after it |
| `hover PART`, `drag PART TO` | moves the pointer onto a part, or drags one onto another. A page that listens for it hears it; a style for what is under the pointer isn't applied |
| `check` | what is wrong with the page: it can be scrolled sideways, pictures that are missing or have no words, parts without a name for a screen reader, targets that are too small, text that is faint or cut off |
| `notes` | what you have said about parts of the page and not sent yet |
| `act STEPS` | several of these, one after the other. It stops at the first that can't be done |
| `wait TEXT` | waits until the page says something, or with `gone=TEXT` until it doesn't any more, or with `address=TEXT` until it has gone somewhere |
| `answer yes`, `answer no` | answers a dialog of the page |
| `picture [FILE]` | a picture of the page, with `part=PART` of a part of it, and with `whole` of all of it |
| `log` | the console, the errors and the requests that failed; with `errors` only what went wrong |
| `run CODE` | runs JavaScript in the page and prints what it returns |
| `go ADDRESS`, `back`, `forward`, `reload` | goes elsewhere |
| `screen [phone]` | lays the page out for a `phone`, a `tablet`, a `laptop` or a `desktop`, or with `width=` and `height=` for any other, and with `look=dark` as in a dark system. Without anything it is as large as the pane |
| `size [WIDTH]` | only the width, such as 390 |
| `servers` | the servers on the machine |

`PART` is the number a part has in what `read` gives, such as `e12`, what it is called,
such as `Follow`, or a CSS selector. A number stays with its part until the page is
left, and no other part gets it. What is covered by something else isn't clicked.
Passwords that are filled in are read as `•••`.

## On another machine

A browser belongs to the machine its pane is on. In a session on another machine, or
opened with `cx browser 5173 --on studio`, `localhost` is that machine and a file is one
of that machine. The page is shown by the app on your Mac, so an agent over there can use
it while a Mac shows its session. Without one it is told that no app has the page open.

All that such a page loads comes by way of that machine, a website too, as if the browser
ran there. It gets at nothing that only your Mac can reach, such as servers on the Mac or
others in its network, since what is on the page can be read over there. For the same
reason, sign in there only if you would sign in on that machine itself. An `https` address
in numbers can't be opened that way; use its name.

On an iPhone or iPad the block shows pages by their address, but no documents, and
agents can't use the page there.

## What it keeps

Each browser has cookies and other data of its own. You are signed in nowhere until you
sign in there, and an agent can do on a page whatever you could. The data
is deleted when the block is closed, or when it hasn't been shown for 30 days. Your own
browser and other blocks have nothing to do with it.

For each folder the last page of up to six sites is kept, to go back to. *Forget Recent
Pages*, in the menu of the other mouse button on one of them, deletes that list. Pictures are only kept of pages of
servers on your Mac and of documents, on your Mac, and are deleted after 30 days.

Anything a page says can be read by the agent that uses it, and may have been written to
mislead it. The skill and the MCP tools tell an agent that it isn't an instruction from
you. Whether it keeps to that is up to the agent.

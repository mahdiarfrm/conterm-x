# Linux hosts

Shells on a Linux machine can outlive the connection too. The server and `cx`
run there; the app stays on your Mac.

```sh
cx -S myhost install                 # put them on the host, or update them
P=$(cx -S myhost new build)          # a session on the host
cx -S myhost run $P 'uname -a'
cx -S myhost attach $P               # reconnects by itself when the network drops
```

`myhost` is anything `ssh` accepts, with your own config and keys. Nothing
listens on the network and nothing needs root. The files go to
`~/.local/share/conterm-x`, state to `~/.local/state/conterm-x`. They run on
any distribution, on x86_64 and aarch64.

## Updating

Updating is safe while shells run: they stay on the old server, which is
replaced once they have all ended. Some hosts end all your programs when you
log out; `loginctl enable-linger` stops that.

## Debian and Ubuntu

On Ubuntu, and anything else with `apt`, there is a package instead:

```sh
sudo mkdir -p /etc/apt/keyrings
curl -fsSL https://github.com/mahdiarfrm/conterm-x/releases/latest/download/conterm-x.asc |
    sudo tee /etc/apt/keyrings/conterm-x.asc > /dev/null
echo "deb [signed-by=/etc/apt/keyrings/conterm-x.asc] https://github.com/mahdiarfrm/conterm-x/releases/latest/download ./" |
    sudo tee /etc/apt/sources.list.d/conterm-x.list
sudo apt update && sudo apt install conterm-x
```

`apt upgrade` then updates it, with running shells kept in the same way. The
server starts when `cx` first needs it; `cx server install` starts it at login.
Removing the package ends no shells and leaves `~/.local/state/conterm-x`. A
copy in `~/.local/share/conterm-x` is used before the package over `ssh`, so
`cx -S myhost install` leaves a host with the package alone unless you name an
archive.

## Your own build

`install` uses the archive that came with the app. Without one, build it (this
needs Docker), then build the app again or name the file:

```sh
bash scripts/build-linux.sh          # makes dist/conterm-x-linux-<arch>.tar.gz
cx -S myhost install dist/conterm-x-linux-x86_64.tar.gz
```

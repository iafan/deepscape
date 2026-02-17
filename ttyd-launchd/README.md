# TTYD LaunchAgent

## Install

```sh
chmod +x install-daemon.sh
./install-daemon.sh
```

This creates a symlink in `~/Library/LaunchAgents/` pointing to the plist file.

## Start

```sh
launchctl load ~/Library/LaunchAgents/com.ttyd.plist
```

## Stop

```sh
launchctl unload ~/Library/LaunchAgents/com.ttyd.plist
```

## Access

TTYD is launched with the `env` command, which allows defining environment
variables via URL arguments (enabled by the `-a` flag).

Open a shell:
```
http://localhost:7681/?arg=zsh
```

Set an environment variable (`FOO=bar`) and open a shell:
```
http://localhost:7681/?arg=FOO%3Dbar&arg=zsh
```

## Logs

- stdout: `/tmp/ttyd.log`
- stderr: `/tmp/ttyd.err`

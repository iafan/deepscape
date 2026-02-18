# TTY Windows

## Using ttyd for Terminal Windows

[ttyd](https://github.com/tsl0922/ttyd) is a tool that shares a terminal over the web. You can use it to bring a terminal shell into a Deepscape window.

### Basic Usage

Start a ttyd server:

```sh
ttyd --writable zsh
```

This starts a web server on `localhost:7681`. Add this URL as a window in Deepscape to get a terminal shell.

### Custom Fonts

ttyd supports customizing the terminal appearance via `-t` flags:

```sh
ttyd --writable -t fontSize=12 -t fontWeight=100 -t fontFamily="JetBrains Mono" zsh
```

However, setting `fontFamily` alone will not work with local fonts — see the section below on loading web fonts.

### Loading Web Fonts in Deepscape

Both standalone Safari and the WebView component used in Deepscape block local fonts to prevent font-based fingerprinting. To use a custom font, you need to load it from the web by injecting a script through the `injectScripts` tab field in a Deepscape configuration file.

Deepscape ships with an example script at `.deepscape/ttyd-jetbrains-font.js` that loads JetBrains Mono from Google Fonts. To use it, add `injectScripts` to a tab in your config:

```json
{
    "tabs": [
        {
            "title": "Terminal",
            "url": "http://localhost:7681",
            "injectScripts": ["ttyd-jetbrains-font.js"]
        }
    ]
}
```

The script loads the font stylesheet and dispatches a resize event once the font is ready so the terminal re-renders correctly.

You can write your own injection scripts for other fonts or customizations. See [Configuration Files](configuration-files.md) for details on the `injectScripts` field.

### Passing Unique Folder ID and Base Port to the Shell

When you have multiple terminal windows, you may want each shell session to know which Deepscape window it belongs to and what port range it can use. You can achieve this by running `env` as the ttyd command with the `-a` flag, which allows passing arguments via the URL query string:

```sh
ttyd -a -W env
```

Then in your config file, use a URL with `arg` query parameters to set environment variables before launching the shell:

```json
{
    "tabs": [
        {
            "title": "Terminal",
            "url": "http://localhost:7681?arg=-C&arg={{DS_PATH_URLENCODED}}&arg=DS_FOLDER_ID%3D{{DS_FOLDER_ID}}&arg=DS_PORT_BASE%3D{{DS_PORT_BASE}}&arg=zsh"
        }
    ]
}
```

URL-decoded, this passes five arguments to `env`: `-C`, `{{DS_PATH_URLENCODED}}` (the working directory), `DS_FOLDER_ID={{DS_FOLDER_ID}}`, `DS_PORT_BASE={{DS_PORT_BASE}}`, and `zsh`. The `-C` flag tells `env` to change to the given directory before running the command, so the shell starts in the Deepscape folder path.

`{{DS_FOLDER_ID}}`, `{{DS_PORT_BASE}}`, `{{DS_PATH}}`, and `{{DS_PATH_URLENCODED}}` are special macros that Deepscape resolves to actual values before opening the URL. For example, the URL above might resolve to:

```
http://localhost:7681?arg=-C&arg=%2FUsers%2Fjohn%2FDocuments%2FMyProject&arg=DS_FOLDER_ID%3Da1b2c3d4&arg=DS_PORT_BASE%3D5180&arg=zsh
```

In this case the shell session would start in `/Users/john/Documents/MyProject` and have `DS_FOLDER_ID=a1b2c3d4` and `DS_PORT_BASE=5180` available as environment variables.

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

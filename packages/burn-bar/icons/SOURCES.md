# Where the provider marks come from

The three marks in this directory are template images (black on transparent) that macOS tints for
the light or dark menu bar. They were made on 2026-12-27 by `tools/mkicons` from art already on
the Mac, nothing downloaded:

| Mark | Source on this Mac | What was done |
|---|---|---|
| `claude@*.png` | `Claude.app` 20.3155.1, `Resources/TrayIconTemplate@3x.png`: the mark Anthropic's own app puts in the menu bar | cropped, scaled to 14.5 pt |
| `codex@*.png` | `ChatGPT.app` 26.1218.51550, `Resources/icon-codex-dark-color.png`: the Codex app icon | the cloud silhouette with the `>_` cut out of it, from the art's colours; the prompt is cut a little bolder so it reads at 16 pt |
| `neon@*.png` | Google's Gemini sparkle: a four-point star, `abs(x)^p + abs(y)^p <= 1`, with p = 0.73 fitted to `Google Drive.app` `gemini.icns` (overlap 0.926 with Google's own 32 px icon) | rasterized at 1024 px, scaled to 14.5 pt |

Neon is Gemini 4 Neon, used through Google's Antigravity CLI, so its mark is the Gemini sparkle.
Codex has no mark of its own in the OpenAI menu bar art; its app icon is the Codex identity.

The marks are the property of their owners (Anthropic, OpenAI, Google) and are here only to
label each provider's figure in a private tool.

Sources and their sha256 (first 16 hex): claude-3x.png eb3faa1ffaf88cf6, codex-dark.png
69fb4384e161be8a. Rebuild with `go run ./tools/mkicons -src DIR -out icons -gemini-p 0.73`.

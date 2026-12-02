# Pocket Gemma

A private AI chat app that runs **entirely on your iPhone**. No server, no account, no internet.
It runs a Gemma 4 E4B model through [llama.cpp](https://github.com/ggml-org/llama.cpp) on the phone's GPU (Metal),
and it can use a few simple **phone tools**: calculator, notes, reminders, calendar, timers, clipboard.

<img src="docs/screenshot.png" width="300" alt="Pocket Gemma running on an iPhone">

## What it does

- **Chat, fully offline.** The model file lives inside the app. Nothing leaves the phone.
- **Tools (toggle with the wrench button):**

  | Tool | What it does |
  |---|---|
  | `calculate` | Exact math (`+ - * / ^ %`, parentheses). The prompt forces the model to use it instead of guessing. |
  | `now` | Current date, time, weekday |
  | `save_note` / `list_notes` / `delete_note` | Notes stored in the app |
  | `add_reminder` | Adds to the Reminders app (with an alarm if a time is given) |
  | `add_event` | Adds to the Calendar app |
  | `set_timer` | Local notification after N minutes |
  | `copy` | Copies text to the clipboard |

  There is **no internet tool on purpose**. The app never makes a network request.
- Saved chat history, stop button, new chat, and an animated dark neon UI.

## Tested on

- **iPhone 16e (8 GB RAM)**, iOS 26, with the Gemma 4 E4B Q4_K_M GGUF (5.3 GB). It loads, and the tool calls work.
  For example, "18% tip on $64.50" calls `calculate` and answers $11.61.
- On an M1 Pro Mac, the same model and prompt run at about 34 tokens/s (llama.cpp). I haven't measured the phone's speed yet.

A 5.3 GB model only fits because of two things:
1. The `com.apple.developer.kernel.increased-memory-limit` entitlement. It works with a free Apple developer account.
2. Loading with `mmap` plus llama.cpp's lazy mode (`LLAMA_LAZY_MODE_ON`). Gemma's large per-layer embedding table
   stays in the memory-mapped file and is read on demand, instead of being copied into RAM.

Phones with **less than 8 GB of RAM will probably not load it**. Use a smaller GGUF there (see below).

## Build it yourself

You need a Mac with Xcode 16+, a USB cable, and an iPhone with 8 GB RAM (iPhone 15 Pro and newer, 16 series, 16e).

```bash
brew install xcodegen
git clone https://github.com/nightguard-labs/pocket-gemma.git
cd pocket-gemma
./setup.sh --model        # gets llama.cpp's xcframework, makes the Xcode project, downloads the model (5.3 GB)
open PocketGemma.xcodeproj
```

In Xcode:
1. **Signing & Capabilities:** pick your team (a free Apple ID works) and change the bundle ID from `com.example.PocketGemma` to your own.
2. Plug in the iPhone, pick it as the run target, and press **Run**.
3. First launch on a free account: on the phone, go to **Settings → General → VPN & Device Management → your Apple ID → Trust**.

### Put the model on the phone

The app loads the first `.gguf` file it finds in its Documents folder. Pick either way to get it there:

- **Finder:** select the iPhone in the sidebar → **Files** → drag the `.gguf` onto **Pocket Gemma**.
- **Terminal (fast over USB, about 2–3 minutes):**
  ```bash
  xcrun devicectl list devices      # copy your iPhone's identifier
  xcrun devicectl device copy to --device <ID> \
    --domain-type appDataContainer --domain-identifier com.example.PocketGemma \
    --source models/gemma-4-E4B-Q4_K_M.gguf --destination Documents/gemma-4-E4B-Q4_K_M.gguf
  ```
  Use the cable and keep the phone unlocked. Over Wi-Fi the copy is slow and can break if the phone sleeps.

Open the app. When the status line says **Ready**, you're set.

## Which model

`setup.sh --model` downloads
[`llmfan46/gemma-4-E4B-it-ultra-uncensored-heretic-GGUF`](https://huggingface.co/llmfan46/gemma-4-E4B-it-ultra-uncensored-heretic-GGUF) (Q4_K_M).
It's a Gemma 4 E4B with its refusals removed using [Heretic](https://github.com/p-e-w/heretic). That's the version I use.
**Any Gemma 4 instruct GGUF works the same way**, including Google's stock one, if you'd rather keep the normal safety tuning.
Just drop a different `.gguf` into the app.

Other model families need a different chat template: see `ChatModel.format()`.

## How it works

| File | What's in it |
|---|---|
| `LlamaEngine.swift` | Thin wrapper over the llama.cpp C API: load, tokenize, stream tokens. It reuses the KV cache for the shared prompt prefix, so each new turn only processes the new text. |
| `ChatModel.swift` | Chat state, the Gemma 4 prompt template (`<|turn>system … <turn|>`), and the tool loop (up to 4 tool calls per message). |
| `Tools.swift` | The phone tools, plus a small exact calculator. It doesn't use `NSExpression`, which crashes on bad input. |
| `App.swift` | The SwiftUI interface |

**Tool calling:** the system prompt asks for `<tool>{"name": ..., "args": {...}}</tool>`. Gemma 4 often answers in its own
native format instead (`<|tool_call>call:name{...}<tool_call|>`), so the parser accepts both, plus loose argument names.
The result goes back to the model as a `[tool result]` turn, and the model writes the final answer.

Things I found while testing:
- Without a hard rule in the prompt, the model did big multiplication in its head and got it wrong.
  With "for ANY arithmetic you MUST call calculate", it uses the tool.
- Relative dates ("tomorrow at 9am") came back as the word "tomorrow" until the prompt included today's date.
  The date parser now also accepts `today` and `tomorrow`.

## Limits

- **Free Apple accounts:** the app stops opening after 7 days until you press Run again. You also can't have more than 3 of your own apps on the phone.
- 4K context. Long chats drop their oldest messages, and **New Chat** resets the context.
- Text only. The vision projector (`mmproj`) isn't wired up.

## License

MIT. llama.cpp is MIT. The model has its own license (Gemma terms), so check its Hugging Face page.

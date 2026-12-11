# Translation services

lingua-subs works with any AI chat service that speaks the OpenAI API, which nearly all of them do. That includes free ones, paid ones, and models that run entirely on your own computer.

## The easy way

Run the installer and choose services from the list. It asks for a key, shows the models that key can use, and tests the ones you pick. The list currently offers:

| Service | Cost |
| --- | --- |
| Google Gemini | free tier |
| OpenRouter | free and paid models |
| Groq | free tier |
| Cerebras | free tier |
| Mistral | free tier and paid |
| OpenAI, Anthropic Claude, xAI Grok | paid |
| DeepSeek | paid, cheap |
| Ollama or LM Studio on your computer | free, nothing leaves your computer |
| Anything else OpenAI-compatible | you type the address |

Add a few. They are tried in the order you add them, and the models of each service from left to right. When a free model reaches its daily limit it is skipped until the limit resets, so a few free services together can carry a lot of watching. **Alt+I** shows which model is in use and which have run out.

When every model has run out, translation pauses and carries on by itself when the first one is back, as long as the video is still open. Gemini's free limit resets at midnight Pacific time, which is 09:00 in central Europe. It counts per Google project, so a second key from the same project does not add to it; another service does. Other services count by the day in UTC or over a rolling day, and when they say how long to wait, lingua-subs waits exactly that long. A model that is only overloaded is tried again after ten minutes, and the next one takes over meanwhile.

## The services file

Everything the installer does ends up in `script-opts/lingua_subs_providers.conf`, one service per line:

```
# name | base address | api key | models, best first
gemini | https://generativelanguage.googleapis.com/v1beta/openai | keychain:gemini | gemini-2.5-flash, gemini-2.0-flash
ollama | http://localhost:11434/v1 |  | llama3.3
```

- **name** is any short word you like.
- **base address** is the part before `/chat/completions`.
- **api key** can take one of four forms:
  - Empty, for local services.
  - The key itself. The installer moves it somewhere safer the next time it runs.
  - `dpapi:...`: encrypted for your Windows account.
  - `keychain:<name>`: kept in the macOS Keychain or the Linux keyring under that name.
- **models** are tried from left to right.

## Settings that matter here

All of these go in `lingua_subs.conf`:

| Setting | What it does |
| --- | --- |
| `local_only=yes` | Only use services on this computer. Nothing is sent anywhere. |
| `max_requests_per_day=200` | Stop online requests after this many a day, so a paid key cannot run up a bill. Alt+I shows today's count. |
| `api_rate=10` | Requests per minute at most. Lower it if a free service keeps saying it is busy. |
| `api_temperature=0.3` | How freely the model translates. `-1` leaves it to the service. |
| `favorite_languages=Spanish,Japanese` | Put these at the top of the language menu. |
| `extra_languages=Old Norse` | Add languages to the menu. The name goes straight to the model, so anything a person would understand works. |

## How much it uses

- A translation: about one request per 80 lines, so a 20-minute video takes around five.
- Speaker names: one request per video.
- Word lookup: one request per new word.
- A marked answer: one request each.

Lines that come back wrong are asked for once more.

Translations are saved. Watching the same video again, or picking a language you already translated, costs nothing. A translation that was interrupted continues where it stopped.

## When a service withdraws a model

Services retire old models from time to time. When a model answers that it no longer exists, lingua-subs does three things:

- It looks at what the service offers now and picks the closest newer one. For example, *gemini-1.5-flash* is followed by *gemini-2.5-flash*, not by the *lite* or *preview* variants.
- It tells you which model took over, and remembers the swap in `lingua_subs_retired.txt`.
- If nothing fits, it skips the model and tells you to pick another one with the installer.

## Ancient languages

Latin, Ancient Greek, Classical Chinese, Biblical Hebrew, Sanskrit, Old English, Old Norse and about fifteen more are available. They only show in the language list once you switch them on: Alt+G ▸ *Settings* ▸ *Ancient languages*, or `ancient_languages=yes`. The installer also asks.

The models learned far less of these languages than of Spanish or French, so translations into them are much rougher. Latin and Ancient Greek come out best, while Akkadian and Sumerian are guesses at best. The first time you pick one, a short note says so.

## Adding a service to the installers' list

Add one line to [install/services.txt](../install/services.txt). Both installers read it.

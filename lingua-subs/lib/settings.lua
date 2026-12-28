--[[
    Every setting and its default.

    People change these in script-opts/lingua_subs.conf; the example file
    in the repository explains each one. The look settings (fonts,
    colours, position...) live in style.lua and are added at the end.
]]

local options = require "mp.options"
local style = require "lib.style"
local S = require "lib.shared"

S.VERSION = "1.3.0"

local o = {
    -- transcription
    whisper_engine = "auto",        -- auto | xxl | ctranslate2
    whisper_path = "",              -- empty = look in the usual places
    model = "large-v2",
    device = "auto",                -- auto | cuda | cpu
    compute_type = "",
    language = "",                  -- spoken language, empty = detect it
    threads = "0",
    max_line_width = "50",
    whisper_extra_args = "",

    -- speakers
    diarize = true,
    diarize_model = "pyannote_v3.1", -- Faster-Whisper-XXL only
    num_speakers = 0,               -- 0 = let the model decide (whisper-ctranslate2 then assumes 2)
    hf_token = "",                  -- whisper-ctranslate2 only: Hugging Face token for speaker detection
    auto_speaker_names = true,

    -- translation
    api_rate = 10,                  -- requests per minute
    api_temperature = 0.3,          -- -1 = let the service decide
    favorite_languages = "",
    extra_languages = "",
    ancient_languages = false,      -- also offer Latin, Ancient Greek... (rougher translations)
    local_only = false,             -- only use translation services on this computer
    max_requests_per_day = 0,       -- 0 = no limit; keeps paid keys from surprise bills

    -- files
    cache_dir = "",
    keep_days = 5,                  -- 0 = keep until you delete them
    auto_load = true,
    ytdl_path = "",
    ytdl_auto_update = false,
    update_check = false,           -- once a day, ask GitHub whether a newer lingua-subs is out
    ffmpeg_path = "",               -- empty = look in the usual places
    export_dir = "",                -- empty = "lingua-subs" in Documents

    -- word lookup and flashcards (off until switched on here or in the menu)
    word_lookup = false,
    lookup_examples = false,
    native_language = "English",    -- explanations are written in this language
    flashcards = "anki",            -- anki | file | both. With anki, cards go to the file while Anki is closed.
    cards_file = "",                -- empty = "lingua-subs cards.tsv" in Documents
    card_screenshot = true,
    anki_url = "http://127.0.0.1:8765",
    anki_deck = "lingua-subs",      -- made when missing
    anki_note_type = "",            -- empty = a "lingua-subs" note type, made when missing
    anki_front_field = "Front",     -- only used with your own note type
    anki_back_field = "Back",
    anki_tags = "lingua-subs",
    anki_subdecks = true,           -- lingua-subs::<video title>::English - Spanish
    anki_path = "",                 -- where Anki is, for "Open Anki"; empty = the usual places
    card_audio = "off",             -- off | voice (a computer voice reads it) | clip (the line from the video)

    -- answering what someone in the video said
    microphone = "",                -- empty = the default microphone
    voice_model = "",               -- Whisper model for spoken answers, empty = the same as model

    -- messages on screen
    message_position = "auto",      -- auto | top-left | top-right | below-title-bar
    message_size = 28,
    messages = "all",               -- all | important (only problems and answers to key presses)
    tips = true,                    -- a short tip now and then, each shown once

    -- look
    theme = "",
    dyslexia_font = "OpenDyslexic",

    -- keys, empty = not bound
    key_menu = "Alt+g",
    key_names = "Alt+n",
    key_redo_names = "Ctrl+Alt+n",
    key_status = "Alt+i",
    key_lookup = "Alt+w",
    key_hide_translation = "Alt+t",
    key_latin = "Alt+l",
    key_messages = "Alt+m",
    key_answer = "Alt+a",
    key_pause_each_line = "Alt+p",
    key_replay_line = "Alt+r",
    key_previous_line = "Ctrl+LEFT",
    key_next_line = "Ctrl+RIGHT",
    key_speed_up = "+",
    key_speed_down = "-",
}
for key, value in pairs(style.defaults) do o[key] = value end
options.read_options(o, "lingua_subs")

S.o = o

-- Languages offered in the menu, and what else the plugin needs to know
-- about them: the code Whisper uses, and the voice Anki can read them in.
--
-- The name is passed to the translator as-is, so anything a human would
-- understand works ("Mexican Spanish"). Add your own with
-- extra_languages= in lingua_subs.conf.

local M = {}

-- roughly ordered by how many people learn or speak them
M.living = {
    "English", "Spanish", "French", "German", "Italian", "Brazilian Portuguese",
    "Japanese", "Korean", "Chinese (Simplified)", "Russian", "Arabic", "Hindi",
    "Dutch", "Turkish", "Polish", "Portuguese (Portugal)", "Swedish", "Indonesian",
    "Vietnamese", "Thai", "Ukrainian", "Romanian", "Greek", "Chinese (Traditional)",
    "Czech", "Hungarian", "Norwegian", "Danish", "Finnish", "Hebrew",
    "Persian", "Bengali", "Urdu", "Malay", "Filipino", "Cantonese",
    "Latin American Spanish", "Tamil", "Telugu", "Marathi", "Punjabi", "Gujarati",
    "Swahili", "Bulgarian", "Serbian", "Croatian", "Slovak", "Catalan",
    "Lithuanian", "Slovenian", "Latvian", "Estonian", "Kannada", "Malayalam",
    "Nepali", "Sinhala", "Burmese", "Khmer", "Lao", "Mongolian",
    "Kazakh", "Uzbek", "Azerbaijani", "Georgian", "Armenian", "Albanian",
    "Macedonian", "Bosnian", "Belarusian", "Icelandic", "Irish", "Welsh",
    "Scottish Gaelic", "Basque", "Galician", "Maltese", "Luxembourgish", "Afrikaans",
    "Amharic", "Hausa", "Yoruba", "Igbo", "Zulu", "Xhosa",
    "Somali", "Kinyarwanda", "Shona", "Malagasy", "Pashto", "Kurdish",
    "Tajik", "Kyrgyz", "Turkmen", "Tatar", "Uyghur", "Tibetan",
    "Javanese", "Sundanese", "Cebuano", "Hmong", "Maori", "Samoan",
    "Hawaiian", "Haitian Creole", "Quechua", "Guarani", "Assamese", "Odia",
    "Sindhi", "Yiddish", "Frisian", "Corsican", "Breton", "Occitan",
    "Faroese", "Greenlandic", "Esperanto",
}

-- Only in the menu when ancient_languages is on. The models learned far
-- less of these, so translations are rougher; the first ones on the
-- list come out best.
M.ancient = {
    "Latin", "Ancient Greek", "Classical Chinese", "Biblical Hebrew", "Koine Greek",
    "Sanskrit", "Old English", "Old Norse", "Middle English", "Classical Arabic",
    "Old French", "Classical Japanese", "Pali", "Old Irish", "Gothic",
    "Old Church Slavonic", "Classical Syriac", "Coptic", "Classical Nahuatl",
    "Middle Egyptian", "Akkadian", "Sumerian",
}

-- The code Whisper uses for a spoken language.
M.codes = {
    English = "en", Spanish = "es", French = "fr", German = "de", Italian = "it",
    ["Brazilian Portuguese"] = "pt", ["Portuguese (Portugal)"] = "pt", Portuguese = "pt",
    Japanese = "ja", Korean = "ko", ["Chinese (Simplified)"] = "zh", ["Chinese (Traditional)"] = "zh",
    Chinese = "zh", Cantonese = "yue", Russian = "ru", Arabic = "ar", Hindi = "hi", Dutch = "nl",
    Turkish = "tr", Polish = "pl", Swedish = "sv", Indonesian = "id", Vietnamese = "vi", Thai = "th",
    Ukrainian = "uk", Romanian = "ro", Greek = "el", Czech = "cs", Hungarian = "hu", Norwegian = "no",
    Danish = "da", Finnish = "fi", Hebrew = "he", Persian = "fa", Bengali = "bn", Urdu = "ur",
    Malay = "ms", Filipino = "tl", Tagalog = "tl", ["Latin American Spanish"] = "es", Tamil = "ta",
    Telugu = "te", Marathi = "mr", Punjabi = "pa", Gujarati = "gu", Swahili = "sw", Bulgarian = "bg",
    Serbian = "sr", Croatian = "hr", Slovak = "sk", Catalan = "ca", Lithuanian = "lt", Slovenian = "sl",
    Latvian = "lv", Estonian = "et", Kannada = "kn", Malayalam = "ml", Nepali = "ne", Sinhala = "si",
    Burmese = "my", Khmer = "km", Lao = "lo", Mongolian = "mn", Kazakh = "kk", Uzbek = "uz",
    Azerbaijani = "az", Georgian = "ka", Armenian = "hy", Albanian = "sq", Macedonian = "mk",
    Bosnian = "bs", Belarusian = "be", Icelandic = "is", Welsh = "cy", Basque = "eu", Galician = "gl",
    Maltese = "mt", Luxembourgish = "lb", Afrikaans = "af", Amharic = "am", Hausa = "ha", Yoruba = "yo",
    Somali = "so", Shona = "sn", Malagasy = "mg", Pashto = "ps", Tajik = "tg", Turkmen = "tk",
    Tatar = "tt", Tibetan = "bo", Javanese = "jw", Sundanese = "su", Maori = "mi", Hawaiian = "haw",
    ["Haitian Creole"] = "ht", Assamese = "as", Sindhi = "sd", Yiddish = "yi", Breton = "br",
    Occitan = "oc", Faroese = "fo", Latin = "la", Sanskrit = "sa",
}

-- The voice Anki reads a card in (its {{tts}} language). Only languages
-- that Windows, macOS, iOS and Android commonly have a voice for.
M.voices = {
    English = "en_US", Spanish = "es_ES", ["Latin American Spanish"] = "es_MX", French = "fr_FR",
    German = "de_DE", Italian = "it_IT", ["Brazilian Portuguese"] = "pt_BR", ["Portuguese (Portugal)"] = "pt_PT",
    Portuguese = "pt_PT", Japanese = "ja_JP", Korean = "ko_KR", ["Chinese (Simplified)"] = "zh_CN",
    Chinese = "zh_CN", ["Chinese (Traditional)"] = "zh_TW", Cantonese = "zh_HK", Russian = "ru_RU",
    Arabic = "ar_SA", Hindi = "hi_IN", Dutch = "nl_NL", Turkish = "tr_TR", Polish = "pl_PL",
    Swedish = "sv_SE", Indonesian = "id_ID", Vietnamese = "vi_VN", Thai = "th_TH", Ukrainian = "uk_UA",
    Romanian = "ro_RO", Greek = "el_GR", Czech = "cs_CZ", Hungarian = "hu_HU", Norwegian = "nb_NO",
    Danish = "da_DK", Finnish = "fi_FI", Hebrew = "he_IL", Malay = "ms_MY", Catalan = "ca_ES",
    Croatian = "hr_HR", Slovak = "sk_SK", Bulgarian = "bg_BG", Tamil = "ta_IN", Telugu = "te_IN",
    Bengali = "bn_IN", Filipino = "fil_PH", Slovenian = "sl_SI",
}

local by_code, by_lower, is_ancient = {}, {}, {}
for name, code in pairs(M.codes) do
    -- the plain name wins for codes several entries share ("pt" -> "Portuguese")
    if not by_code[code] or #name < #by_code[code] then by_code[code] = name end
end
for _, list in ipairs({ M.living, M.ancient }) do
    for _, name in ipairs(list) do by_lower[name:lower()] = name end
end
for name in pairs(M.codes) do by_lower[name:lower()] = by_lower[name:lower()] or name end
for _, name in ipairs(M.ancient) do is_ancient[name] = true end

-- "en", "english" or "English" -> "English"
function M.name(text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return nil end
    return by_code[text:lower()] or by_lower[text:lower()]
        or (text:sub(1, 1):upper() .. text:sub(2):lower())
end

function M.code(name) return name and M.codes[M.name(name)] end
function M.voice(name) return name and M.voices[M.name(name)] end
function M.is_ancient(name) return is_ancient[name] == true end

return M

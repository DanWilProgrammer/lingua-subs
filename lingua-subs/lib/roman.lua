--[[
    Writing a line in Latin letters, so a learner can read it aloud:
    "Привет" as "Privet", "안녕하세요" as "annyeonghaseyo".

    Alphabets that map letter by letter (Cyrillic, Greek, Korean Hangul)
    are done here, instantly and for free. Chinese characters, Japanese,
    Arabic, Hebrew, the Indian scripts, Thai and the rest need to know
    the words, so the AI writes those (pinyin for Chinese, romaji for
    Japanese) and this file only says which lines need it.
]]

local M = {}

-- every character of a UTF-8 string, as its code point and its bytes
local function chars(s)
    local i, n = 1, #s
    return function()
        if i > n then return nil end
        local c = s:byte(i)
        local len = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
        local cp = c
        if len == 2 then
            cp = (c % 0x20) * 0x40 + (s:byte(i + 1) or 0x80) % 0x40
        elseif len == 3 then
            cp = (c % 0x10) * 0x1000 + ((s:byte(i + 1) or 0x80) % 0x40) * 0x40 + (s:byte(i + 2) or 0x80) % 0x40
        elseif len == 4 then
            cp = (c % 0x08) * 0x40000 + ((s:byte(i + 1) or 0x80) % 0x40) * 0x1000
                + ((s:byte(i + 2) or 0x80) % 0x40) * 0x40 + (s:byte(i + 3) or 0x80) % 0x40
        end
        local ch = s:sub(i, i + len - 1)
        i = i + len
        return cp, ch
    end
end

local function codepoint(ch)
    for cp in chars(ch) do return cp end
end

-- Which script a character is in, as far as this file cares: nil for
-- Latin, digits, punctuation and emoji, which stay as they are.
local function script(cp)
    if cp < 0x370 then return nil end
    if cp <= 0x3FF or (cp >= 0x1F00 and cp <= 0x1FFF) then return "greek" end
    if cp <= 0x52F then return "cyrillic" end
    if cp >= 0xAC00 and cp <= 0xD7A3 then return "hangul" end
    if (cp >= 0x1E00 and cp <= 0x1EFF) or (cp >= 0x2000 and cp <= 0x2BFF) or (cp >= 0x3000 and cp <= 0x303F)
        or (cp >= 0xE000 and cp <= 0xF8FF) or (cp >= 0xFE00 and cp <= 0xFE6F) or (cp >= 0xFF00 and cp <= 0xFF65)
        or (cp >= 0x1F000 and cp < 0x20000) then
        return nil
    end
    return "ai"
end

-- "local" when this file can write the text in Latin letters, "ai" when
-- the AI has to, nil when it already is in Latin letters
function M.needs(text)
    local found
    for cp in chars(text or "") do
        local s = script(cp)
        if s == "ai" then return "ai" end
        found = found or s
    end
    return found and "local" or nil
end

local function title_case(s)
    return s:sub(1, 1):upper() .. s:sub(2)
end

---------------------------------------------------------------------
-- Cyrillic: Russian, with the letters of Ukrainian, Belarusian,
-- Serbian, Macedonian and Kazakh
---------------------------------------------------------------------

local CYRILLIC = {}
for pair in ([[а=a б=b в=v г=g д=d е=e ё=yo ж=zh з=z и=i й=y к=k л=l м=m н=n о=o п=p р=r с=s т=t у=u ф=f
    х=kh ц=ts ч=ch ш=sh щ=shch ъ= ы=y ь=' э=e ю=yu я=ya є=ye і=i ї=yi ґ=g ў=w ђ=đ ј=j љ=lj њ=nj ћ=ć џ=dž
    ѓ=gj ќ=kj ѕ=dz ә=ä ғ=ğ қ=q ң=ñ ө=ö ұ=ū ү=ü һ=h]]):gmatch("%S+") do
    local letter, latin = pair:match("^(.-)=(.*)$")
    CYRILLIC[codepoint(letter)] = latin
end
-- Ukrainian (it has і, ї, є or ґ) says г as h and и as y
local UKRAINIAN = { [codepoint("г")] = "h", [codepoint("и")] = "y" }

local function cyrillic_lower(cp)
    if cp >= 0x410 and cp <= 0x42F then return cp + 0x20, true end
    if cp >= 0x400 and cp <= 0x40F then return cp + 0x50, true end
    if cp >= 0x460 and cp <= 0x52F and cp % 2 == 0 then return cp + 1, true end
    return cp, false
end

---------------------------------------------------------------------
-- Greek, modern pronunciation; polytonic letters lose their accents
---------------------------------------------------------------------

local GREEK = {}
for pair in ([[α=a β=v γ=g δ=d ε=e ζ=z η=i θ=th ι=i κ=k λ=l μ=m ν=n ξ=x ο=o π=p ρ=r σ=s ς=s τ=t υ=y φ=f
    χ=ch ψ=ps ω=o ά=a έ=e ή=i ί=i ό=o ύ=y ώ=o ϊ=i ϋ=y ΐ=i ΰ=y]]):gmatch("%S+") do
    local letter, latin = pair:match("^(.-)=(.*)$")
    GREEK[codepoint(letter)] = latin
end
-- two letters read as one sound, and how some sound at the start of a word
local PAIRS, AT_START = {}, {}
local function pair_key(text)
    local a, b
    for cp in chars(text) do
        if a then b = cp else a = cp end
    end
    return a * 0x10000 + b
end
for text, latin in pairs({ ["ου"] = "ou", ["αυ"] = "av", ["ευ"] = "ev", ["γγ"] = "ng", ["γκ"] = "ng", ["μπ"] = "mb", ["ντ"] = "nd" }) do
    PAIRS[pair_key(text)] = latin
end
for text, latin in pairs({ ["γκ"] = "g", ["μπ"] = "b", ["ντ"] = "d" }) do AT_START[pair_key(text)] = latin end
-- an accent on the second letter of a pair changes nothing
local UNACCENTED = { [0x3CD] = 0x3C5, [0x3CC] = 0x3BF, [0x3AF] = 0x3B9 }

-- the plain lower-case letter behind an accented or capital Greek one
local POLYTONIC = { "α", "ε", "η", "ι", "ο", "υ", "ω" }
local function greek_lower(cp)
    if cp >= 0x391 and cp <= 0x3A9 then return cp + 0x20, true end
    local accented = { [0x386] = 0x3AC, [0x388] = 0x3AD, [0x389] = 0x3AE, [0x38A] = 0x3AF, [0x38C] = 0x3CC, [0x38E] = 0x3CD, [0x38F] = 0x3CE }
    if accented[cp] then return accented[cp], true end
    if cp >= 0x1F00 and cp <= 0x1F6F then
        local row = math.floor((cp - 0x1F00) / 16) + 1
        return codepoint(POLYTONIC[row]), (cp % 16) >= 8
    end
    if cp >= 0x1F70 and cp <= 0x1F7D then return codepoint(POLYTONIC[math.floor((cp - 0x1F70) / 2) + 1]), false end
    local plain = { { 0x1F80, 0x1F8F, "α" }, { 0x1F90, 0x1F9F, "η" }, { 0x1FA0, 0x1FAF, "ω" }, { 0x1FB0, 0x1FBC, "α" },
        { 0x1FC2, 0x1FCC, "η" }, { 0x1FD0, 0x1FDB, "ι" }, { 0x1FE0, 0x1FE3, "υ" }, { 0x1FE4, 0x1FE5, "ρ" },
        { 0x1FE6, 0x1FEB, "υ" }, { 0x1FEC, 0x1FEC, "ρ" }, { 0x1FF2, 0x1FFC, "ω" } }
    for _, r in ipairs(plain) do
        if cp >= r[1] and cp <= r[2] then return codepoint(r[3]), (cp % 16) >= 8 end
    end
    return cp, false
end

---------------------------------------------------------------------
-- Korean Hangul, Revised Romanization, with the sound changes a reader
-- most often meets: a final consonant carried over to a following
-- vowel, and the nasal sounds before ㄴ and ㅁ
---------------------------------------------------------------------

local INITIAL = { "g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h" }
local VOWEL = { "a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi",
    "yu", "eu", "ui", "i" }
-- a final consonant as it sounds at the end, and when a vowel follows
-- (what stays, what moves on)
local FINAL = {
    { "", "", "" }, { "k", "", "g" }, { "k", "", "kk" }, { "k", "k", "s" }, { "n", "", "n" }, { "n", "n", "j" },
    { "n", "n", "" }, { "t", "", "d" }, { "l", "", "r" }, { "k", "l", "g" }, { "m", "l", "m" }, { "l", "l", "b" },
    { "l", "l", "s" }, { "l", "l", "t" }, { "p", "l", "p" }, { "l", "", "r" }, { "m", "", "m" }, { "p", "", "b" },
    { "p", "p", "s" }, { "t", "", "s" }, { "t", "", "ss" }, { "ng", "ng", "" }, { "t", "", "j" }, { "t", "", "ch" },
    { "k", "", "k" }, { "t", "", "t" }, { "p", "", "p" }, { "t", "", "" },
}

local function hangul_word(syllables)
    local out = {}
    for i, s in ipairs(syllables) do
        local n = s - 0xAC00
        local l, v, t = math.floor(n / 588) + 1, math.floor((n % 588) / 28) + 1, n % 28 + 1
        local initial = syllables.carry[i] or INITIAL[l]
        local final = FINAL[t][1]
        local nxt = syllables[i + 1]
        if nxt and t > 1 then
            local nl = math.floor((nxt - 0xAC00) / 588) + 1
            if nl == 12 then
                -- 한국어: the k of 국 is said with the vowel after it
                final = FINAL[t][2]
                syllables.carry[i + 1] = FINAL[t][3]
            elseif nl == 3 or nl == 7 then
                -- 감사합니다: p before n or m is said m
                final = ({ k = "ng", t = "n", p = "m", l = "l", n = "n", m = "m", ng = "ng" })[final] or final
                if final == "l" and nl == 3 then syllables.carry[i + 1] = "l" end
            elseif nl == 6 and (final == "l" or final == "n") then
                -- 신라, 별로: n or l next to r is said l
                final = "l"
                syllables.carry[i + 1] = "l"
            end
        end
        out[#out + 1] = initial .. VOWEL[v] .. final
    end
    return table.concat(out)
end

---------------------------------------------------------------------

-- The text in Latin letters, or nil when the AI has to do it (or it
-- already is in Latin letters).
function M.latin(text)
    if M.needs(text) ~= "local" then return nil end
    local list = {}
    for cp, ch in chars(text) do list[#list + 1] = { cp = cp, ch = ch } end
    local ukrainian = false
    for _, c in ipairs(list) do
        if c.cp == 0x456 or c.cp == 0x457 or c.cp == 0x454 or c.cp == 0x491 or c.cp == 0x406 or c.cp == 0x407
            or c.cp == 0x404 or c.cp == 0x490 then
            ukrainian = true
        end
    end

    local out, i = {}, 1
    local function letter_at(k)
        local c = list[k]
        if not c then return nil end
        local s = script(c.cp)
        return s and s ~= "ai" and s
    end
    while i <= #list do
        local c = list[i]
        local s = script(c.cp)
        if s == "cyrillic" then
            local low, upper = cyrillic_lower(c.cp)
            local latin = (ukrainian and UKRAINIAN[low]) or CYRILLIC[low] or c.ch
            if upper and latin ~= "" then
                local next_low, next_upper = cyrillic_lower(list[i + 1] and list[i + 1].cp or 0)
                latin = (next_upper and CYRILLIC[next_low]) and latin:upper() or title_case(latin)
            end
            out[#out + 1] = latin
            i = i + 1
        elseif s == "greek" then
            local low, upper = greek_lower(c.cp)
            local latin, step = GREEK[low] or c.ch, 1
            local second = list[i + 1] and greek_lower(list[i + 1].cp)
            if second and GREEK[low] then
                local key = low * 0x10000 + (UNACCENTED[second] or second)
                local pair = (not letter_at(i - 1) and AT_START[key]) or PAIRS[key]
                if pair then latin, step = pair, 2 end
            end
            if upper and latin ~= "" then latin = title_case(latin) end
            out[#out + 1] = latin
            i = i + step
        elseif s == "hangul" then
            local word = { carry = {} }
            while list[i] and script(list[i].cp) == "hangul" do
                word[#word + 1] = list[i].cp
                i = i + 1
            end
            out[#out + 1] = hangul_word(word)
        else
            out[#out + 1] = c.ch
            i = i + 1
        end
    end
    return table.concat(out)
end

-- How the AI should write each kind of language, for its prompts.
M.STYLE = "pinyin with tone marks for Mandarin Chinese, Jyutping for Cantonese, Hepburn romaji for Japanese, "
    .. "and the usual simple romanization for any other language"

-- Languages whose translations need the AI for Latin letters: asking
-- along with the translation saves a request later.
local AI_LANGUAGES = {
    "chinese", "cantonese", "japanese", "arabic", "persian", "hebrew", "yiddish", "hindi", "urdu", "bengali",
    "tamil", "telugu", "marathi", "punjabi", "gujarati", "kannada", "malayalam", "nepali", "sinhala", "burmese",
    "khmer", "lao", "thai", "georgian", "armenian", "amharic", "pashto", "tibetan", "uyghur", "sindhi",
    "assamese", "odia", "sanskrit", "pali", "syriac", "coptic",
}
function M.ai_language(name)
    name = (name or ""):lower()
    for _, l in ipairs(AI_LANGUAGES) do
        if name:find(l, 1, true) then return true end
    end
    return false
end

return M

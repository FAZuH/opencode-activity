--!strict
-- The popover, in the app's dropdown look (`menu-v2`, `opencode-ui/src/popover`): a raised surface
-- with 6 pt corners 2 pt around its rows, 4 pt row highlights, group titles as its list headers
-- (12 pt, faint) on 28 pt rows, labels 12 pt in. Its groups are Catch up, Working and Recent, each row a
-- session card that a click opens in its tab: the title, then the folder with the age (a dot
-- before it in Catch up, the spinner and how long it has run while it works), and for a blocked session what it waits for. Under the list, a hairline and
-- the filter; beside it, while the pointer rests on a card, a card with the session's context.

local ui = require("@opencode/ui")
local model = require("./model")
local reply = require("./reply")

export type Env = {
    I18n: I18nService,
    sections: model.Sections,
    now: number,
    -- The filter's text, lowercased and trimmed.
    query: string,
    filter: Editor,
    -- The card whose context shows, `<server>:<id>`.
    hovered: string?,
    serverName: (serverId: string) -> string,
    open: (entry: model.Entry) -> (),
    hover: (entry: model.Entry, entered: boolean) -> (),
    -- The pointer entered or left the list.
    hoverList: (entered: boolean) -> (),
    -- The pointer entered or left the reply card.
    hoverCard: (entered: boolean) -> (),
    -- Replying from the card: the fields typed answers go in (one per typable question, in
    -- order), a form's draft and its answer so far, and what is being sent.
    answers: { Editor },
    -- Which question of a form shows (1-based), and moving to another.
    tab: (b: model.Question) -> number,
    setTab: (b: model.Question, tab: number) -> (),
    -- Goes to the next question, or sends the answers from the last.
    advance: (b: model.Question) -> (),
    -- Whether a question has an answer yet, and which answer field is a question's.
    answered: (b: model.Question, f: model.Field) -> boolean,
    typedIndex: (b: model.Question, f: model.Field) -> number,
    -- Where the card shows, kept from when it first showed.
    cardTop: (key: string, top: number) -> number,
    -- Gives an answer field the keyboard.
    focusAnswer: (field: Editor) -> (),
    draft: (b: model.Question) -> reply.Draft,
    answer: (b: model.Question) -> { [string]: any }?,
    sending: { kind: string, id: string?, choice: string? },
    pick: (b: model.Question, f: model.Field, value: string) -> (),
    submit: (b: model.Question) -> (),
    decide: (b: model.Permission, decision: string) -> (),
    -- A press beside the list, where no context card shows.
    dismiss: () -> (),
    -- A press on the card off its controls: the keyboard to its answer field when it has one, else
    -- back to the field that had it.
    keepFocus: (field: Editor?) -> (),
    -- ← on a blocked row: its reply card, with the keyboard in it.
    enterCard: (e: model.Entry) -> (),
    -- Escape or → in the reply card: the keyboard back to its row.
    leaveCard: (e: model.Entry) -> (),
}

-- `menu-v2`'s measures, and what the hover card's placement adds up.
local INSET = 2
local GROUP_H = 28
-- Above a group title that follows another group.
local GROUP_HEAD = 4
local CARD_H = 46
local LIST_MAX_H = 520
local WIDTH = 320
-- The context card's width, and the room the popover always keeps for it beside the list: the
-- popover never changes size as the card comes and goes, so nothing in it moves.
local HOVER_W = 340
-- The filter row and the hairline over it.
local FOOT_H = 37
-- About how many characters of the callout's text fit on its line, and the most it shows.
local CALLOUT_CHARS = 44
local CALLOUT_MAX = 84

local SURFACE = table.freeze({
    key = "inbox-pill-card",
    w = WIDTH,
    radius = INSET + 4,
    fill = "surface-1",
    shadow = "floating",
    clip = true,
} :: UiBoxProps)
local LIST = table.freeze({
    key = "inbox-pill-list",
    direction = "col",
    role = "list",
    focusGroup = true,
    w = "full",
    pad = INSET,
    maxH = LIST_MAX_H,
    scrollY = true,
} :: UiFrameProps)
local GROUP = table.freeze({ w = "full", h = GROUP_H, pl = 12, pr = 6, gap = 6, align = "center" } :: UiBoxProps)
local GROUP_NEXT = table.freeze({ w = "full", h = GROUP_H + GROUP_HEAD, pt = GROUP_HEAD, pl = 12, pr = 6, gap = 6, align = "center" } :: UiBoxProps)
-- A group's title, as Rune's popovers title their lists (Session details' "Extensions"): 13 pt
-- regular, faint.
local GROUP_TEXT = table.freeze({ size = 13, lineHeight = 18, color = "text-faint", noWrap = true } :: UiTextProps)

-- The lit fill of a row or an answer, under its content: while the pointer is on it, or the
-- keyboard is (a focus group draws no focus ring), as Rune's menus light their rows. Its row is a
-- hover group, which shows it.
local LIT = table.freeze({
    key = "lit",
    pin = { top = 0, left = 0, right = 0, bottom = 0 },
    radius = 4,
    fill = "surface-hover",
    revealOnHover = true,
    -- Shows and goes at once, as the rest of the reply card does.
    enter = "none",
    exit = "none",
} :: any) :: UiBoxProps

-- A session's row: a frame, so a blocked one takes ← into its reply card.
local CARD = table.freeze({
    direction = "col",
    w = "full",
    pl = 12,
    pr = 10,
    py = 6,
    gap = 2,
    radius = 4,
    role = "button",
    hoverGroup = true,
    hoverTransition = "instant",
} :: UiFrameProps)
local LINE1 = table.freeze({ w = "full", h = 16, gap = 8, align = "center" } :: UiBoxProps)
local LINE2 = table.freeze({ w = "full", h = 16, gap = 8, align = "center" } :: UiBoxProps)
local function textStyle(size: number, color: Color, weight: FontWeight?, opacity: number?): UiTextProps
    return table.freeze({
        size = size,
        lineHeight = 16,
        color = color,
        weight = weight or "regular",
        opacity = opacity,
        noWrap = true,
        truncate = true,
        grow = 1,
        shrink = true,
        minW = 0,
        dir = "auto",
    }) :: any
end
local TITLE = textStyle(13, "text-chrome", "medium")
-- The folder and the age, the group titles' size, as Rune's sidebar sets a session's folder
-- beside its title.
local LINE = textStyle(13, "text-weak")
local AGE = table.freeze({ size = 13, lineHeight = 16, color = "text-faint", tabular = true, noWrap = true } :: UiTextProps)
-- A Catch up row's age after a 6 pt dot (the accent, or the danger red for a run that failed),
-- and a working row's time after the spinner.
local AGE_DOT = table.freeze({ gap = 6, align = "center" } :: UiBoxProps)
-- What a blocked card waits for, in an outlined box.
local CALLOUT = table.freeze({ w = "full", mt = 4, px = 8, py = 6, gap = 1, radius = 6, fill = "surface-2", border = "border-weak" } :: UiBoxProps)
local CALLOUT_HEAD = table.freeze({ size = 12, weight = "medium", lineHeight = 16, color = "text-chrome", noWrap = true, truncate = true } :: UiTextProps)
local CALLOUT_TEXT = table.freeze({ size = 12, lineHeight = 16, color = "text-weak", wrap = true, w = "full" } :: UiTextProps)

local EMPTY = table.freeze({ w = "full", h = 56, center = true } :: UiBoxProps)
local EMPTY_TEXT = table.freeze({ size = 13, color = "text-faint" } :: UiTextProps)
-- The filter under the list, as the Search sessions dialog draws its search: an icon and a bare
-- field, a hairline between it and the list.
local SEARCH_H = 36
local SEARCH = table.freeze({ key = "inbox-pill-search", w = "full", h = SEARCH_H, pl = 14, pr = 10, gap = 8, align = "center" } :: UiBoxProps)

-- Rune fades each node in as it appears and out as it goes (its default presence transition),
-- every node on its own. The reply card shows, changes and goes at once, so every node in it opts
-- out (`enter` and `exit` "none", which Rune's `ui` reads though the plugin types don't list them).
local function now<T>(props: T): T
    local t = table.clone(props :: any)
    t.enter = "none"
    t.exit = "none"
    return table.freeze(t) :: any
end

-- A frame's props: its style with this draw's own (a frame takes one props table).
local function with<T>(style: T, props: { [string]: any }): T
    local t = table.clone(style :: any)
    for k, value in props do
        t[k] = value
    end
    return t :: any
end

-- The reply card, in the popover's own look (its surface, 6 pt corners and shadow, rows 2 pt in
-- with 4 pt highlights, labels 12 pt in): the question as its heading with the progress at its
-- end, its answers as rows, and under a hairline, as the Filter row sits, the typed answer
-- with the next or send button.
local HOVER = now({
    key = "inbox-pill-hover",
    direction = "col",
    role = "group",
    -- Back to the row it answers: Escape, or → toward the list.
    keys = { "Escape", "ArrowRight" },
    w = HOVER_W,
    maxH = LIST_MAX_H + FOOT_H,
    radius = INSET + 4,
    fill = "surface-1",
    shadow = "floating",
    clip = true,
} :: UiFrameProps)
local BODY = now({ w = "full", pad = INSET, scrollY = true, shrink = true, minH = 0 } :: UiBoxProps)
local HEADER = now({ w = "full", pl = 12, pr = 2, pt = 4, pb = 4, gap = 8, align = "start" } :: UiBoxProps)
local HEADING = now({ size = 13, weight = "medium", lineHeight = 18, color = "text-chrome", wrap = true, grow = 1, shrink = true, minW = 0, pt = 3, dir = "auto" } :: UiTextProps)
local ACTIONS = now({ gap = 4, align = "center" } :: UiBoxProps)
local SEGMENTS = now({ gap = 2, align = "center" } :: UiBoxProps)
local SEGMENT = now({ w = 20, h = 20, radius = 4, center = true, role = "button", hover = "surface-hover", hoverTransition = "instant" } :: UiBoxProps)
-- The answers: one Tab stop, ↑ and ↓ between them, Space or Return to pick.
local OPTIONS = now({ key = "ans-options", direction = "col", w = "full", role = "list", focusGroup = true } :: UiFrameProps)
local OPTION = now({ w = "full", minH = 32, pl = 12, pr = 10, py = 6, gap = 10, radius = 4, role = "button", hoverTransition = "instant" } :: UiBoxProps)
local MARK_SLOT = now({ w = 16, h = 18, center = true } :: UiBoxProps)
local OPTION_TEXTS = now({ grow = 1, shrink = true, minW = 0, gap = 1 } :: UiBoxProps)
local LABEL = now({ size = 13, lineHeight = 18, color = "text-chrome", wrap = true, w = "full", dir = "auto" } :: UiTextProps)
local DESC = now({ size = 12, lineHeight = 16, color = "text-weak", wrap = true, w = "full", dir = "auto" } :: UiTextProps)
-- The typed answer's row, the Filter row's height: the button sits 4 pt from the hairline, the
-- card's bottom and its end alike.
local BAR = now({ w = "full", h = 36, pl = 14, pr = 4, gap = 8, align = "center" } :: UiBoxProps)
local ADVANCE = now({ key = "ans-submit-wrap", w = 28, h = 28 } :: UiBoxProps)
-- A permission: what it wants to do, the tool's arguments, and the three answers.
local REQUEST = now({ size = 13, weight = "medium", lineHeight = 18, color = "text-chrome", wrap = true, w = "full", pl = 12, pr = 10, pt = 7, pb = 4, dir = "auto" } :: UiTextProps)
local ARGS_ROW = now({ w = "full", px = 10, pt = 2 } :: UiBoxProps)
local ARGS = now({ w = "full", px = 8, py = 6, gap = 1, radius = 4, border = "border-weak" } :: UiBoxProps)
local ARG = now({ size = 11, lineHeight = 15, color = "text-weak", mono = true, wrap = true, w = "full" } :: UiTextProps)
local FOOTER = now({ w = "full", px = 10, pt = 8, pb = 8, gap = 6, align = "center", justify = "end" } :: UiBoxProps)
-- The most of a permission's arguments the card lists.
local MAX_ARGS = 8

local M = {}

function M.key(e: model.Entry): string
    return `{e.session.serverId}:{e.session.id}`
end

-- "now" under a minute, then minutes, hours and days, as the built-in Inbox writes ages.
local function age(I18n: I18nService, ms: number): string
    local s = math.max(0, math.floor(ms / 1000))
    if s < 60 then
        return I18n:T("age.now")
    elseif s < 3600 then
        return I18n:T("age.minutes", { count = math.floor(s / 60) })
    elseif s < 86400 then
        return I18n:T("age.hours", { count = math.floor(s / 3600) })
    end
    return I18n:T("age.days", { count = math.floor(s / 86400) })
end

local function waits(e: model.Entry): boolean
    return e.status == "approval" or e.status == "input"
end

-- How long a run has gone: seconds under a minute, then as an age.
local function elapsed(I18n: I18nService, ms: number): string
    local s = math.max(0, math.floor(ms / 1000))
    if s < 60 then
        return I18n:T("age.seconds", { count = s })
    end
    return age(I18n, ms)
end

local function line(env: Env, e: model.Entry): string
    local folder = model.folder(e.session.directory)
    if e.status == "failed" then
        return `{env.I18n:T("status.failed")} · {folder}`
    end
    return folder
end

local function clip(text: string, max: number): string
    local flat = string.gsub(text, "%s+", " ")
    local n = utf8.len(flat)
    if n and n > max then
        local cut = utf8.offset(flat, max) or (#flat + 1)
        return string.sub(flat, 1, cut - 1) .. "…"
    end
    return flat
end

-- The callout's text and about how many lines it takes.
local function calloutText(e: model.Entry): (string?, number)
    local blocked = e.blocked
    if blocked == nil or blocked.text == "" then
        return nil, 0
    end
    local text = clip(blocked.text, CALLOUT_MAX)
    return text, if (utf8.len(text) or #text) > CALLOUT_CHARS then 2 else 1
end

local function cardHeight(e: model.Entry): number
    if not waits(e) then
        return CARD_H
    end
    local _, lines = calloutText(e)
    return CARD_H + 4 + 6 + 16 + (if lines > 0 then 1 + lines * 16 else 0) + 6
end

-- What a row reads as: its title, what it waits for (or its state), its folder and its age.
local function rowLabel(env: Env, e: model.Entry, title: string): string
    local I18n = env.I18n
    local parts = { title }
    if e.status == "approval" or e.status == "input" then
        table.insert(parts, I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer"))
        local text = calloutText(e)
        if text then
            table.insert(parts, text)
        end
    elseif e.status == "working" then
        table.insert(parts, I18n:T("badge.working") .. " " .. elapsed(I18n, env.now - e.since))
    elseif e.status == "failed" then
        table.insert(parts, I18n:T("badge.failed"))
    elseif e.unread then
        table.insert(parts, I18n:T("badge.unread"))
    end
    table.insert(parts, model.folder(e.session.directory))
    if e.status ~= "working" then
        table.insert(parts, age(I18n, env.now - e.since))
    end
    return table.concat(parts, ", ")
end

local function card(v: View, env: Env, e: model.Entry): ui.Node
    local s = e.session
    local I18n = env.I18n
    local title = if s.title ~= "" then s.title else I18n:T("untitled")
    local head: { ui.Node } = { ui.text(title, TITLE) }
    local foot: { ui.Node } = { ui.text(line(env, e), LINE) }
    if e.status == "working" then
        -- Working: Rune's activity spinner before how long the run has gone.
        local spinner = ui.icon("radar", { size = 12, color = "icon-weak" })
        table.insert(foot, ui.row(AGE_DOT, { spinner, ui.text(elapsed(I18n, env.now - e.since), AGE) }))
    else
        local when = ui.text(age(I18n, env.now - e.since), AGE)
        -- In Catch up (waiting on you, or finished since anyone looked): a dot before the age.
        if waits(e) or e.unread then
            local dot = ui.box({ w = 6, h = 6, radius = 3, fill = if e.status == "failed" then "status-danger" else "accent" })
            table.insert(foot, ui.row(AGE_DOT, { dot, when }))
        else
            table.insert(foot, when)
        end
    end
    local kids: { ui.Node } = { ui.box(LIT), ui.row(LINE1, head), ui.row(LINE2, foot) }
    if waits(e) then
        local heading = I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer")
        local text = calloutText(e)
        local body: { ui.Node } = { ui.text(heading, CALLOUT_HEAD) }
        if text then
            table.insert(body, ui.text(text, CALLOUT_TEXT))
        end
        table.insert(kids, ui.col(CALLOUT, body))
    end
    return ui.frame(with(CARD, {
        key = `row-{M.key(e)}`,
        label = rowLabel(env, e, title),
        press = "surface-press",
        onPress = v:Handler(function()
            env.open(e)
        end),
        onHover = v:Handler(function(ev)
            env.hover(e, ev.entered == true)
        end),
        -- ← on a blocked row: into its reply card, which sits on that side.
        keys = if waits(e) then { "ArrowLeft" } else nil,
        onKey = if waits(e)
            then v:Handler(function()
                env.enterCard(e)
            end)
            else nil,
    }), kids)
end

local function lines(text: string, chars: number): number
    return math.max(1, math.ceil((utf8.len(text) or #text) / chars))
end

-- About how tall the reply card draws, so it can stay inside the popover's height.
local function hovercardHeight(env: Env, e: model.Entry): number
    local b = e.blocked
    if b == nil then
        return 4 + 29 + 44
    elseif b.kind == "permission" then
        local h = 4 + 11 + lines(b.text, 40) * 18 + 44
        if #b.input > 0 then
            h += 14 + math.min(#b.input, MAX_ARGS) * 15
        end
        return h
    end
    local f = b.fields[env.tab(b)]
    if f == nil then
        return 80
    end
    local h = 4 + 11 + lines(if f.description ~= "" then f.description else f.title, 34) * 18
    for _, o in reply.options(f, env.I18n) do
        h += 12 + lines(o.label, 34) * 18 + (if o.description then 1 + lines(o.description, 38) * 16 else 0)
    end
    return h + 37
end

-- An answer's mark (`question-option-check`): a circle for one answer, a square for several,
-- accent with a dot or a tick once picked.
local function mark(multi: boolean, on: boolean, busy: boolean): ui.Node
    if busy then
        return ui.box(MARK_SLOT, { ui.loader(now({ size = 12 })) })
    end
    local radius = if multi then 4 else 8
    if on then
        local inner = if multi then ui.icon("check", now({ size = 14, color = "icon-on-accent" })) else ui.box(now({ w = 6, h = 6, radius = 3, fill = "icon-on-accent" }))
        return ui.box(MARK_SLOT, { ui.box(now({ w = 16, h = 16, radius = radius, center = true, fill = "accent" }), { inner }) })
    end
    return ui.box(MARK_SLOT, { ui.box(now({ w = 16, h = 16, radius = radius, fill = "surface-1", border = "border-strong" })) })
end

local function questionBody(v: View, env: Env, b: model.Question, kids: { ui.Node }, foot: { ui.Node })
    local I18n = env.I18n
    local draft = env.draft(b)
    local sending = env.sending
    local busy = sending.kind == "sending" and sending.id == b.id
    local tab = env.tab(b)
    local f = b.fields[tab]
    if f == nil then
        return
    end
    local last = tab == #b.fields
    local multi = f.kind == "multi"
    local question = if f.description ~= "" then f.description else f.title

    -- The heading: the question, and the progress when there are several.
    local actions: { ui.Node } = {}
    if #b.fields > 1 then
        local segments: { ui.Node } = {}
        for i, g in b.fields do
            local done = env.answered(b, g)
            table.insert(segments, ui.box(SEGMENT, {
                key = `ans-seg-{i}`,
                label = I18n:T(if i == tab then "answer.question.current" else "answer.question", { number = i, total = #b.fields }),
                onPress = v:Handler(function()
                    env.setTab(b, i)
                end),
            }, { ui.box(now({ w = 14, h = 2, fill = if i == tab then "icon-weak" elseif done then "accent" else "surface-4" })) }))
        end
        table.insert(actions, ui.row(SEGMENTS, segments))
    end
    local heading: { ui.Node } = { ui.text(question, HEADING) }
    if #actions > 0 then
        table.insert(heading, ui.row(ACTIONS, actions))
    end
    table.insert(kids, ui.row(HEADER, heading))

    -- The answers.
    local options: { ui.Node } = {}
    for _, o in reply.options(f, I18n) do
        local on = reply.picked(draft, f.key, o.value)
        local texts: { ui.Node } = { ui.text(o.label, LABEL) }
        if o.description then
            table.insert(texts, ui.text(o.description, DESC))
        end
        table.insert(options, ui.row(OPTION, {
            key = `ans-{f.key}-{o.value}`,
            -- Assistive tech doesn't read a button's selected state, so the label says it.
            label = if on then I18n:T("answer.picked", { label = o.label }) else o.label,
            -- Buttons (Rune moves a radio group's pick with its focus, and a pick here goes on to the
            -- next question), picked by their fill and label: a selected-capable row draws no focus
            -- ring.
            role = "button",
            disabled = busy,
            align = if o.description then "start" else "center",
            fill = if on then "surface-3" else nil,
            hoverGroup = true,
            press = "surface-press",
            onPress = v:Handler(function()
                env.pick(b, f, o.value)
            end),
        }, { ui.box(LIT), mark(multi, on, busy and sending.choice == `{f.key}={o.value}`), ui.col(OPTION_TEXTS, texts) }))
    end
    if #options > 0 then
        table.insert(kids, ui.frame(OPTIONS, options))
    end

    -- The bar: the typed answer and the next or send button. A single question answered with one
    -- pick needs neither: the pick sends it.
    local field: Editor? = nil
    if reply.typable(f) then
        field = env.answers[env.typedIndex(b, f)]
    end
    -- One answer to pick and no typing: the pick sends it (a lone question) or goes on.
    if field == nil and not multi and (reply.instant(b) or not last) then
        return
    end
    local bar: { ui.Node } = {}
    if field then
        table.insert(bar, ui.row(now({
            key = `ans-typed-row-{f.key}`,
            grow = 1,
            shrink = true,
            minW = 0,
            h = 28,
            align = "center",
        }), {
            ui.field(now({
                key = `ans-typed-{f.key}`,
                -- Escape: back to the row (the editor's `KeyPressed`).
                keys = { "Escape" },
                editor = field,
                variant = "bare",
                placeholder = I18n:T(if f.kind == "number" then "answer.number" elseif #f.options > 0 then "answer.custom" else "answer.text"),
                label = question,
                disabled = busy,
                grow = 1,
            })),
        }))
    end
    local ready = not last or env.answer(b) ~= nil
    local sendingNow = busy and sending.choice == "submit"
    -- The composer's advance button (`composer_advance_button`): 28 pt, the submit look on the last
    -- question and the neutral one before it, faded (not disabled, which drops its fill) while
    -- there's nothing to send. Rune's `ui.button` draws those looks, but sets an icon-only button's
    -- icon 4.5 pt off centre (it keeps room for a label) and fades it in on its own; `ui.iconButton`
    -- draws no look at all. So it's a bare `ui.button` for the look and the press, with the arrow
    -- (or the spinner while it sends) drawn over its centre; presses pass through to the button.
    local glyph = if sendingNow
        then ui.loader(now({ size = 14, pin = { top = 7, left = 7 } }))
        else ui.icon(if last then "arrow-up" else "arrow-right", now({
            size = 16,
            color = if last then "bg-base" else "text-base",
            pin = { top = 6, left = 6 },
        }))
    table.insert(bar, ui.box(ADVANCE, { opacity = if ready or sendingNow then nil else (if last then 0.4 else 0.5) }, {
        ui.button(now({
            key = "ans-submit",
            variant = if last then "submit" else "neutral",
            label = I18n:T(if last then "answer.send" else "answer.next"),
            help = I18n:T(if last then "answer.send" else "answer.next"),
            w = 28,
            h = 28,
            disabled = busy,
            onPress = v:Handler(function()
                if ready and not busy then
                    env.advance(b)
                end
            end),
        })),
        glyph,
    }))
    -- A press anywhere on the bar but its button types into the field: its padding is part of it.
    table.insert(foot, ui.row(BAR, {
        justify = if field then nil else "end",
        onPress = if field
            then v:Handler(function()
                env.focusAnswer(field)
            end)
            else nil,
        -- Pressable, but no control of its own: not a Tab stop.
        role = "group",
        focusable = false,
    }, bar))
end

local function permissionBody(v: View, env: Env, b: model.Permission, kids: { ui.Node }, foot: { ui.Node })
    local I18n = env.I18n
    local sending = env.sending
    local busy = sending.kind == "sending" and sending.id == b.id
    table.insert(kids, ui.text(if b.text ~= "" then b.text else I18n:T("waiting.permission"), REQUEST))
    if #b.input > 0 then
        local args: { ui.Node } = {}
        for i, line in b.input do
            if i > MAX_ARGS then
                break
            end
            table.insert(args, ui.text(line, ARG))
        end
        table.insert(kids, ui.box(ARGS_ROW, { ui.col(ARGS, args) }))
    end
    local function answer(decision: string, label: string, variant: ButtonVariant): ui.Node
        return ui.button(now({
            key = `perm-{decision}`,
            text = I18n:T(label),
            variant = variant,
            size = "small",
            disabled = busy,
            loading = busy and sending.choice == decision,
            onPress = v:Handler(function()
                env.decide(b, decision)
            end),
        }))
    end
    table.insert(foot, ui.row(FOOTER, {
        answer("reject", "permission.deny", "ghost"),
        answer("always", "permission.always", "neutral"),
        answer("once", "permission.once", "primary"),
    }))
end

-- The answer field of the question a blocked entry's card shows, when it takes typing.
local function typedField(env: Env, e: model.Entry): Editor?
    local b = e.blocked
    if b == nil or b.kind ~= "question" then
        return nil
    end
    local f = b.fields[env.tab(b)]
    if f == nil or not reply.typable(f) then
        return nil
    end
    return env.answers[env.typedIndex(b, f)]
end

-- The reply card of a blocked session: the question with its answers, or the permission request
-- with its decisions, answerable here.
local function hovercard(v: View, env: Env, e: model.Entry): ui.Node
    local I18n = env.I18n
    local kids: { ui.Node } = {}
    local foot: { ui.Node } = {}
    local b = e.blocked
    if b and b.kind == "question" then
        questionBody(v, env, b, kids, foot)
    elseif b and b.kind == "permission" then
        permissionBody(v, env, b, kids, foot)
    else
        -- What it waits for isn't known here (another server's session): answer it in its tab.
        table.insert(kids, ui.text(I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer"), REQUEST))
        table.insert(foot, ui.row(FOOTER, {
            ui.button(now({
                key = "ans-open",
                text = I18n:T("answer.open"),
                variant = "primary",
                size = "small",
                onPress = v:Handler(function()
                    env.open(e)
                end),
            })),
        }))
    end
    local parts: { ui.Node } = { ui.col(BODY, kids) }
    if #foot > 0 then
        -- The typed answer sits under a hairline as the Filter row does; the permission's
        -- answers sit under the request without one.
        if b and b.kind == "question" then
            table.insert(parts, ui.divider(now({})))
        end
        for _, node in foot do
            table.insert(parts, node)
        end
    end
    local title = if e.session.title ~= "" then e.session.title else I18n:T("untitled")
    return ui.frame(with(HOVER, {
        label = I18n:T("reply.label", { title = title }),
        onKey = v:Handler(function()
            env.leaveCard(e)
        end),
    }), parts)
end

function M.render(v: View, env: Env): ui.Node
    local I18n = env.I18n
    local sec = env.sections
    local rows: { ui.Node } = {}
    -- How far down the list the next row's top sits.
    local y = INSET
    local hovered: model.Entry? = nil
    local hoveredTop = 0

    local function group(id: string, title: string, entries: { model.Entry })
        local shown: { model.Entry } = {}
        for _, e in entries do
            if model.matches(e, env.query) then
                table.insert(shown, e)
            end
        end
        if #shown == 0 then
            return
        end
        local first = #rows == 0
        local after = ui.text(tostring(#shown), GROUP_TEXT)
        table.insert(rows, ui.row(if first then GROUP else GROUP_NEXT, { key = `group-{id}` }, { ui.text(title, GROUP_TEXT), after }))
        y += if first then GROUP_H else GROUP_H + GROUP_HEAD
        for _, e in shown do
            if env.hovered == M.key(e) then
                hovered = e
                hoveredTop = y
            end
            table.insert(rows, card(v, env, e))
            y += cardHeight(e)
        end
    end

    group("catchup", I18n:T("section.catchup"), sec.needs)
    group("working", I18n:T("section.working"), sec.working)
    group("recent", I18n:T("section.recent"), sec.recent)
    if #rows == 0 then
        table.insert(rows, ui.box(EMPTY, { ui.text(I18n:T(if env.query ~= "" then "empty.filter" else "empty"), EMPTY_TEXT) }))
    end

    -- First in the tree, so Tab goes Filter → the list → the reply card, but drawn at the bottom.
    local search = ui.row(SEARCH, { pin = { left = 0, right = 0, bottom = 0 } }, {
        ui.icon("filter", { size = 16, color = "icon-weak" }),
        ui.field({
            key = "inbox-pill-filter",
            editor = env.filter,
            -- ↓ and ↑ to the first and last row (the editor's `KeyPressed`).
            keys = { "ArrowDown", "ArrowUp" },
            placeholder = I18n:T("filter"),
            variant = "bare",
            label = I18n:T("filter"),
            grow = 1,
        }),
    })
    local list = ui.col(SURFACE, { role = "group", label = I18n:T("inbox") }, {
        search,
        -- One Tab stop: ↑ ↓ Home End and type-ahead move between rows, Return opens one, and ←
        -- on a blocked row goes into its reply card (the row's own key).
        ui.frame(with(LIST, {
            onHover = v:Handler(function(ev)
                env.hoverList(ev.entered == true)
            end),
        }), rows),
        ui.divider(),
        -- The filter's room, under the hairline.
        ui.box({ w = "full", h = SEARCH_H }),
    })
    -- The context card, pinned in the room kept beside the list: level with the card it tells about,
    -- kept inside the popover's height.
    local listH = math.min(y + INSET, LIST_MAX_H) + FOOT_H
    local h = hovered
    local slot: { ui.Node } = {}
    if h and waits(h) then
        -- Where it first showed, so rows moving under it don't move it while it's being answered.
        local top = env.cardTop(M.key(h), math.max(0, math.min(hoveredTop, listH - hovercardHeight(env, h))))
        table.insert(slot, ui.box(now({
            key = `inbox-pill-hover-pin-{M.key(h)}`,
            pin = { top = top, right = 0 },
            onHover = v:Handler(function(ev)
                env.hoverCard(ev.entered == true)
            end),
            -- A press on the card's heading or padding stays on the card (else it reaches the room
            -- beside the list, whose press closes the popover), and the keyboard goes back to the
            -- field that had it.
            onPress = v:Handler(function()
                env.keepFocus(typedField(env, h))
            end),
            role = "group",
            focusable = false,
        }), { hovercard(v, env, h) }))
    end
    local beside = ui.box({
        key = "inbox-pill-hover-slot",
        w = HOVER_W,
        h = "full",
        pin = { top = 0, left = 0 },
        -- A press beside the list closes the popover, but it's no Tab stop (Rune makes anything
        -- pressable a button, and a Tab stop, unless it's a group).
        role = "group",
        focusable = false,
        onPress = v:Handler(function()
            env.dismiss()
        end),
    }, slot)
    -- The card meets the list's edge with no gap and draws over it, as Rune's flyouts do: the list
    -- comes first, and the card's room, kept by the padding, is pinned after it.
    return ui.row({ key = "inbox-pill-root", pl = HOVER_W, align = "start" }, { list, beside })
end

return M
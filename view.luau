--!strict
-- The popover, in the app's dropdown look (`menu-v2`, `opencode-ui/src/popover`): a raised surface
-- with 6 pt corners 2 pt around its rows, 4 pt row highlights, group titles as its list headers
-- (12 pt, faint) on 28 pt rows, labels 12 pt in. Its groups are Blocked, Working and Recent, each row a
-- session card that a click opens in its tab: the title with the status mark at its end, then the
-- folder with the age, and for a blocked session what it waits for. The open session's card is
-- the accent. Under the list, a hairline and the filter; beside it, while the pointer rests on a
-- card, a card with the session's context.

local ui = require("@opencode/ui")
local model = require("./model")
local reply = require("./reply")

export type Env = {
    I18n: I18nService,
    sections: model.Sections,
    -- The open session's id and its parent's, so a subagent's root reads as open too.
    routed: { [string]: boolean },
    now: number,
    expanded: boolean,
    limit: number,
    -- The filter's text, lowercased and trimmed.
    query: string,
    filter: Editor,
    -- The card whose context shows, `<server>:<id>`.
    hovered: string?,
    serverName: (serverId: string) -> string,
    open: (entry: model.Entry) -> (),
    hover: (entry: model.Entry, entered: boolean) -> (),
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
    cancel: (b: model.Question) -> (),
    decide: (b: model.Permission, decision: string) -> (),
    -- A press beside the list, where no context card shows.
    dismiss: () -> (),
    toggleMore: () -> (),
}

-- `menu-v2`'s measures, and what the hover card's placement adds up.
local INSET = 2
local GROUP_H = 28
-- Above a group title that follows another group.
local GROUP_HEAD = 4
local CARD_H = 46
local MORE_H = 28
local LIST_MAX_H = 520
local WIDTH = 320
-- The context card's width, and the room the popover always keeps for it beside the list: the
-- popover never changes size as the card comes and goes, so nothing in it moves.
local HOVER_W = 340
local HOVER_GAP = 6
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
-- A group's title: Desktop's list header, 12 pt on 18, faint (`popover::HEADER`).
local GROUP_TEXT = table.freeze({ size = 12, lineHeight = 18, color = "text-faint", noWrap = true } :: UiTextProps)
local ALERT_DOT = table.freeze({ w = 6, h = 6, radius = 3, fill = "status-danger" } :: UiBoxProps)

local CARD = table.freeze({
    w = "full",
    pl = 12,
    pr = 10,
    py = 6,
    gap = 2,
    radius = 4,
    role = "button",
    hoverTransition = "instant",
} :: UiBoxProps)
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
local TITLE_ON = textStyle(13, "text-on-accent", "medium")
local LINE = textStyle(12, "text-weak")
local LINE_ON = textStyle(12, "text-on-accent", nil, 0.84)
local AGE = table.freeze({ size = 12, lineHeight = 16, color = "text-faint", tabular = true, noWrap = true } :: UiTextProps)
local AGE_ON = table.freeze({ size = 12, lineHeight = 16, color = "text-on-accent", opacity = 0.84, tabular = true, noWrap = true } :: UiTextProps)
-- What a blocked card waits for, in an outlined box.
local CALLOUT = table.freeze({ w = "full", mt = 4, px = 8, py = 6, gap = 1, radius = 6, border = "border-weak" } :: UiBoxProps)
local CALLOUT_ON = table.freeze({ w = "full", mt = 4, px = 8, py = 6, gap = 1, radius = 6, border = ui.hex("#FFFFFF59") } :: UiBoxProps)
local CALLOUT_HEAD = table.freeze({ size = 12, weight = "medium", lineHeight = 16, color = "text-chrome", noWrap = true, truncate = true } :: UiTextProps)
local CALLOUT_HEAD_ON = table.freeze({ size = 12, weight = "medium", lineHeight = 16, color = "text-on-accent", noWrap = true, truncate = true } :: UiTextProps)
local CALLOUT_TEXT = table.freeze({ size = 12, lineHeight = 16, color = "text-weak", wrap = true, w = "full" } :: UiTextProps)
local CALLOUT_TEXT_ON = table.freeze({ size = 12, lineHeight = 16, color = "text-on-accent", opacity = 0.84, wrap = true, w = "full" } :: UiTextProps)

local MORE = table.freeze({
    key = "inbox-pill-more",
    w = "full",
    h = MORE_H,
    pl = 12,
    align = "center",
    radius = 4,
    role = "button",
    hover = "surface-hover",
    press = "surface-press",
    hoverTransition = "instant",
} :: UiBoxProps)
local MORE_TEXT = table.freeze({ size = 13, lineHeight = 16, color = "text-weak", noWrap = true } :: UiTextProps)
local EMPTY = table.freeze({ w = "full", h = 56, center = true } :: UiBoxProps)
local EMPTY_TEXT = table.freeze({ size = 13, color = "text-faint" } :: UiTextProps)
-- The filter under the list, as the Search sessions dialog draws its search: an icon and a bare
-- field, a hairline between it and the list.
local SEARCH = table.freeze({ key = "inbox-pill-search", w = "full", h = 36, pl = 14, pr = 10, gap = 8, align = "center" } :: UiBoxProps)

-- The reply card, as Rune's question dock draws a question (its composer style,
-- `question-answer-composer.css`): 10 pt corners, 16 pt in, the question as its heading with the
-- progress and × at its end, borderless answer rows that reach 6 pt from the card's edges, and
-- under them a bar with the typed answer and the next or send button.
local HOVER = table.freeze({
    key = "inbox-pill-hover",
    w = HOVER_W,
    maxH = LIST_MAX_H + FOOT_H,
    scrollY = true,
    pl = 16,
    pr = 16,
    pt = 10,
    pb = 8,
    gap = 4,
    radius = 10,
    fill = "surface-1",
    shadow = "floating",
} :: UiBoxProps)
local HEADER = table.freeze({ w = "full", gap = 12, align = "start" } :: UiBoxProps)
local HEADING = table.freeze({ size = 13, weight = "medium", lineHeight = 16, color = "text-chrome", wrap = true, grow = 1, shrink = true, minW = 0, pt = 6, dir = "auto" } :: UiTextProps)
local ACTIONS = table.freeze({ gap = 8, align = "center", mr = -3 } :: UiBoxProps)
local CLOSE = table.freeze({ key = "ans-dismiss", role = "button", w = 28, h = 28, radius = 6, center = true, hover = "surface-hover", press = "surface-press", hoverTransition = "instant" } :: UiBoxProps)
local SEGMENTS = table.freeze({ gap = 2, align = "center" } :: UiBoxProps)
local SEGMENT = table.freeze({ w = 20, h = 20, radius = 4, center = true, role = "button", hover = "surface-hover", hoverTransition = "instant" } :: UiBoxProps)
local OPTIONS = table.freeze({ w = "full", gap = 1, ml = -10, mr = -6 } :: UiBoxProps)
local OPTION = table.freeze({ w = "full", minH = 34, px = 10, py = 7, gap = 10, align = "start", radius = 6, role = "button", hoverTransition = "instant" } :: UiBoxProps)
local MARK_SLOT = table.freeze({ w = 16, h = 20, center = true } :: UiBoxProps)
local OPTION_TEXTS = table.freeze({ grow = 1, shrink = true, minW = 0, gap = 2 } :: UiBoxProps)
local LABEL = table.freeze({ size = 13, lineHeight = 20, color = "text-chrome", wrap = true, w = "full", dir = "auto" } :: UiTextProps)
local DESC = table.freeze({ size = 12, lineHeight = 16, color = "text-weak", wrap = true, w = "full", dir = "auto" } :: UiTextProps)
local BAR = table.freeze({ w = "full", mt = 6, pl = 10, pr = 4, py = 4, gap = 4, minH = 38, align = "center", radius = 10, border = "border-weak" } :: UiBoxProps)
local ADVANCE = table.freeze({ key = "ans-submit", role = "button", w = 28, h = 28, radius = 6, center = true, hoverTransition = "instant" } :: UiBoxProps)
-- A permission: what it wants to do, the tool's arguments, and the three answers.
local REQUEST = table.freeze({ size = 13, weight = "medium", lineHeight = 16, color = "text-chrome", wrap = true, w = "full", pt = 6, dir = "auto" } :: UiTextProps)
local ARGS = table.freeze({ w = "full", mt = 6, px = 10, py = 8, gap = 1, radius = 6, border = "border-weak" } :: UiBoxProps)
local ARG = table.freeze({ size = 11, lineHeight = 15, color = "text-weak", mono = true, wrap = true, w = "full" } :: UiTextProps)
local FOOTER = table.freeze({ w = "full", mt = 10, mb = 2, gap = 6, align = "center", justify = "end" } :: UiBoxProps)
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

local function dot(size: number, fill: Color, opacity: number?): ui.Node
    return ui.box({ w = size, h = size, radius = size / 2, fill = fill, opacity = opacity })
end

-- The mark at the title's end: Rune's activity spinner while it works, else a dot.
local function mark(e: model.Entry, on: boolean): ui.Node?
    if e.status == "working" then
        return ui.icon("radar", { size = 14, color = if on then "icon-on-accent" else "icon-weak" })
    elseif e.status == "failed" then
        return dot(6, "status-danger")
    elseif e.status == "unread" then
        return dot(6, if on then "icon-on-accent" else "accent")
    elseif e.status == "idle" then
        return if on then dot(6, "icon-on-accent", 0.55) else dot(6, "border-strong")
    end
    return nil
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

local function card(v: View, env: Env, e: model.Entry): ui.Node
    local s = e.session
    local I18n = env.I18n
    local title = if s.title ~= "" then s.title else I18n:T("untitled")
    local on = env.routed[s.id] == true
    local head: { ui.Node } = { ui.text(title, if on then TITLE_ON else TITLE) }
    local m = mark(e, on)
    if m then
        table.insert(head, m)
    end
    local foot: { ui.Node } = { ui.text(line(env, e), if on then LINE_ON else LINE) }
    if e.status ~= "working" then
        table.insert(foot, ui.text(age(I18n, env.now - e.since), if on then AGE_ON else AGE))
    end
    local kids: { ui.Node } = { ui.row(LINE1, head), ui.row(LINE2, foot) }
    if waits(e) then
        local heading = I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer")
        local text = calloutText(e)
        local body: { ui.Node } = { ui.text(heading, if on then CALLOUT_HEAD_ON else CALLOUT_HEAD) }
        if text then
            table.insert(body, ui.text(text, if on then CALLOUT_TEXT_ON else CALLOUT_TEXT))
        end
        table.insert(kids, ui.col(if on then CALLOUT_ON else CALLOUT, body))
    end
    return ui.col(CARD, {
        key = `row-{M.key(e)}`,
        label = title,
        fill = if on then "accent" else nil,
        hover = if on then nil else "surface-hover",
        press = if on then nil else "surface-press",
        onPress = v:Handler(function()
            env.open(e)
        end),
        onHover = v:Handler(function(ev)
            env.hover(e, ev.entered == true)
        end),
    }, kids)
end

local function lines(text: string, chars: number): number
    return math.max(1, math.ceil((utf8.len(text) or #text) / chars))
end

-- About how tall the reply card draws, so it can stay inside the popover's height.
local function hovercardHeight(env: Env, e: model.Entry): number
    local b = e.blocked
    if b == nil then
        return 10 + 22 + 40 + 8
    elseif b.kind == "permission" then
        local h = 10 + 6 + lines(b.text, 40) * 16 + 12 + 28 + 8
        if #b.input > 0 then
            h += 22 + math.min(#b.input, MAX_ARGS) * 15
        end
        return h
    end
    local f = b.fields[env.tab(b)]
    if f == nil then
        return 80
    end
    local h = 10 + 6 + lines(if f.description ~= "" then f.description else f.title, 34) * 16 + 4
    for _, o in reply.options(f, env.I18n) do
        h += 15 + lines(o.label, 32) * 20 + (if o.description then 2 + lines(o.description, 36) * 16 else 0)
    end
    return h + 44 + 8
end

-- An answer's mark (`question-option-check`): a circle for one answer, a square for several,
-- accent with a dot or a tick once picked.
local function mark(multi: boolean, on: boolean, busy: boolean): ui.Node
    if busy then
        return ui.box(MARK_SLOT, { ui.loader({ size = 12 }) })
    end
    local radius = if multi then 4 else 8
    if on then
        local inner = if multi then ui.icon("check", { size = 14, color = "icon-on-accent" }) else ui.box({ w = 6, h = 6, radius = 3, fill = "icon-on-accent" })
        return ui.box(MARK_SLOT, { ui.box({ w = 16, h = 16, radius = radius, center = true, fill = "accent" }, { inner }) })
    end
    return ui.box(MARK_SLOT, { ui.box({ w = 16, h = 16, radius = radius, fill = "surface-1", border = "border-strong" }) })
end

local function questionBody(v: View, env: Env, b: model.Question, kids: { ui.Node })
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

    -- The heading: the question, then the progress (several questions) and ×.
    local actions: { ui.Node } = {}
    if #b.fields > 1 then
        local segments: { ui.Node } = {}
        for i, g in b.fields do
            local done = env.answered(b, g)
            table.insert(segments, ui.box(SEGMENT, {
                key = `ans-seg-{i}`,
                label = I18n:T("answer.question", { number = i }),
                onPress = v:Handler(function()
                    env.setTab(b, i)
                end),
            }, { ui.box({ w = 14, h = 2, fill = if i == tab then "icon-weak" elseif done then "accent" else "surface-4" }) }))
        end
        table.insert(actions, ui.row(SEGMENTS, segments))
    end
    table.insert(actions, ui.row(CLOSE, {
        label = I18n:T("answer.dismiss"),
        help = I18n:T("answer.dismiss"),
        disabled = busy,
        onPress = v:Handler(function()
            env.cancel(b)
        end),
    }, { if busy and sending.choice == "dismiss" then ui.loader({ size = 14 }) else ui.icon("close", { size = 16, color = "icon-weak" }) }))
    table.insert(kids, ui.row(HEADER, { ui.text(question, HEADING), ui.row(ACTIONS, actions) }))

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
            label = o.label,
            disabled = busy,
            align = if o.description then "start" else "center",
            fill = if on then "surface-3" else nil,
            hover = if on then nil else "surface-hover",
            press = "surface-press",
            onPress = v:Handler(function()
                env.pick(b, f, o.value)
            end),
        }, { mark(multi, on, busy and sending.choice == `{f.key}={o.value}`), ui.col(OPTION_TEXTS, texts) }))
    end
    if #options > 0 then
        table.insert(kids, ui.col(OPTIONS, options))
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
        table.insert(bar, ui.row({
            key = `ans-typed-row-{f.key}`,
            grow = 1,
            shrink = true,
            minW = 0,
            minH = 28,
            align = "center",
            onPress = v:Handler(function()
                env.focusAnswer(field)
            end),
        }, {
            ui.field({
                key = `ans-typed-{f.key}`,
                editor = field,
                variant = "bare",
                placeholder = I18n:T(if f.kind == "number" then "answer.number" elseif #f.options > 0 then "answer.custom" else "answer.text"),
                label = question,
                disabled = busy,
                grow = 1,
            }),
        }))
    end
    local ready = not last or env.answer(b) ~= nil
    local sendingNow = busy and sending.choice == "submit"
    table.insert(bar, ui.row(ADVANCE, {
        label = I18n:T(if last then "answer.send" else "answer.next"),
        help = I18n:T(if last then "answer.send" else "answer.next"),
        disabled = busy or not ready,
        opacity = if ready then nil else 0.4,
        fill = if last then "surface-inverse" else "surface-3",
        hover = if ready and not last then "surface-hover" else nil,
        onPress = v:Handler(function()
            env.advance(b)
        end),
    }, {
        if sendingNow then ui.loader({ size = 14 })
            else ui.icon(if last then "arrow-up" else "arrow-right", { size = 16, color = if last then "bg-base" else "icon-base" }),
    }))
    table.insert(kids, ui.row(if field then BAR else FOOTER, bar))
end

local function permissionBody(v: View, env: Env, b: model.Permission, kids: { ui.Node })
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
        table.insert(kids, ui.col(ARGS, args))
    end
    local function answer(decision: string, label: string, variant: ButtonVariant): ui.Node
        return ui.button({
            key = `perm-{decision}`,
            text = I18n:T(label),
            variant = variant,
            size = "small",
            disabled = busy,
            loading = busy and sending.choice == decision,
            onPress = v:Handler(function()
                env.decide(b, decision)
            end),
        })
    end
    table.insert(kids, ui.row(FOOTER, {
        answer("reject", "permission.deny", "ghost"),
        answer("always", "permission.always", "neutral"),
        answer("once", "permission.once", "primary"),
    }))
end

-- The reply card of a blocked session: the question with its answers, or the permission request
-- with its decisions, answerable here.
local function hovercard(v: View, env: Env, e: model.Entry): ui.Node
    local I18n = env.I18n
    local kids: { ui.Node } = {}
    local b = e.blocked
    if b and b.kind == "question" then
        questionBody(v, env, b, kids)
    elseif b and b.kind == "permission" then
        permissionBody(v, env, b, kids)
    else
        -- What it waits for isn't known here (another server's session): answer it in its tab.
        table.insert(kids, ui.text(I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer"), REQUEST))
        table.insert(kids, ui.row(FOOTER, {
            ui.button({
                key = "ans-open",
                text = I18n:T("answer.open"),
                variant = "primary",
                size = "small",
                onPress = v:Handler(function()
                    env.open(e)
                end),
            }),
        }))
    end
    return ui.col(HOVER, kids)
end

function M.render(v: View, env: Env): ui.Node
    local I18n = env.I18n
    local sec = env.sections
    local rows: { ui.Node } = {}
    -- How far down the list the next row's top sits.
    local y = INSET
    local hovered: model.Entry? = nil
    local hoveredTop = 0

    local function group(id: string, title: string, entries: { model.Entry }, total: number?, alert: boolean?)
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
        local after = if alert then ui.box(ALERT_DOT) else ui.text(tostring(if env.query ~= "" then #shown else (total or #shown)), GROUP_TEXT)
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

    group("blocked", I18n:T("section.blocked"), sec.needs, nil, true)
    group("working", I18n:T("section.working"), sec.working)
    local recent = sec.recent
    if env.query == "" and not env.expanded and #recent > env.limit then
        local capped = {}
        for i = 1, env.limit do
            capped[i] = recent[i]
        end
        recent = capped
    end
    group("recent", I18n:T("section.recent"), recent, sec.recentTotal)
    if env.query == "" and sec.recentTotal > env.limit then
        table.insert(
            rows,
            ui.row(MORE, {
                label = I18n:T(if env.expanded then "less" else "more"),
                onPress = v:Handler(function()
                    env.toggleMore()
                end),
            }, { ui.text(I18n:T(if env.expanded then "less" else "more"), MORE_TEXT) })
        )
    end
    if #rows == 0 then
        table.insert(rows, ui.box(EMPTY, { ui.text(I18n:T(if env.query ~= "" then "empty.filter" else "empty"), EMPTY_TEXT) }))
    end

    local list = ui.col(SURFACE, { role = "group", label = I18n:T("inbox") }, {
        ui.frame(LIST, rows),
        ui.divider(),
        ui.row(SEARCH, {
            ui.icon("filter", { size = 16, color = "icon-weak" }),
            ui.field({
                key = "inbox-pill-filter",
                editor = env.filter,
                placeholder = I18n:T("filter"),
                variant = "bare",
                label = I18n:T("filter"),
                grow = 1,
            }),
        }),
    })
    -- The context card, pinned in the room kept beside the list: level with the card it tells about,
    -- kept inside the popover's height.
    local listH = math.min(y + INSET, LIST_MAX_H) + FOOT_H
    local h = hovered
    local slot: { ui.Node } = {}
    if h and waits(h) then
        -- Where it first showed, so rows moving under it don't move it while it's being answered.
        local top = env.cardTop(M.key(h), math.max(0, math.min(hoveredTop, listH - hovercardHeight(env, h))))
        table.insert(slot, ui.box({
            key = `inbox-pill-hover-pin-{M.key(h)}`,
            pin = { top = top, right = 0 },
            onHover = v:Handler(function(ev)
                env.hoverCard(ev.entered == true)
            end),
        }, { hovercard(v, env, h) }))
    end
    local beside = ui.box({
        key = "inbox-pill-hover-slot",
        w = HOVER_W,
        h = "full",
        onPress = v:Handler(function()
            env.dismiss()
        end),
    }, slot)
    return ui.row({ key = "inbox-pill-root", gap = HOVER_GAP, align = "start" }, { beside, list })
end

return M
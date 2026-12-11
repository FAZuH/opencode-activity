--!strict
-- Inbox dialog, using Rune's session picker's search header and compact rows.

local ui = require("@opencode/ui")
local model = require("./model")
local reply = require("./reply")

export type Env = {
    I18n: I18nService,
    sections: model.Sections,
    -- The sidebar's project logos, keyed by server and project id.
    projectIcons: { [string]: string },
    now: number,
    query: string,
    search: Editor,
    narrow: boolean,
    replying: model.Entry?,
    open: (entry: model.Entry) -> (),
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
    -- Gives an answer field the keyboard.
    focusAnswer: (field: Editor) -> (),
    draft: (b: model.Question) -> reply.Draft,
    answer: (b: model.Question) -> { [string]: any }?,
    sending: { kind: string, id: string?, choice: string? },
    pick: (b: model.Question, f: model.Field, value: string) -> (),
    submit: (b: model.Question) -> (),
    decide: (b: model.Permission, decision: string) -> (),
    -- ← on a blocked row: its reply card, with the keyboard in it.
    enterCard: (e: model.Entry) -> (),
    -- Escape or → in the reply card: the keyboard back to its row.
    leaveCard: (e: model.Entry) -> (),
}

local CALLOUT_MAX = 84

local LIST = table.freeze({
    key = "inbox-pill-list",
    direction = "col",
    role = "list",
    focusGroup = true,
    w = "full",
    px = 6,
    pb = 6,
    gap = 2,
    grow = 1,
    shrink = true,
    minH = 0,
    scrollY = true,
} :: UiFrameProps)
local GROUP = table.freeze({ w = "full", h = 30, pt = 8, px = 8, gap = 6, align = "center" } :: UiBoxProps)
local GROUP_TEXT = table.freeze({ size = 12, lineHeight = 18, color = "text-muted", noWrap = true } :: UiTextProps)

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
    direction = "row",
    grow = 1,
    shrink = true,
    minW = 0,
    pl = 8,
    pr = 6,
    gap = 8,
    align = "center",
    radius = 6,
    role = "button",
    hoverGroup = true,
    hoverTransition = "instant",
} :: UiFrameProps)
local TITLE = table.freeze({ size = 13, lineHeight = 18, color = "text-chrome", noWrap = true, truncate = true, shrink = true, minW = 0, dir = "auto" } :: UiTextProps)
local LINE = table.freeze({ size = 13, lineHeight = 18, color = "text-faint", noWrap = true, truncate = true, shrink = true, minW = 0, dir = "auto" } :: UiTextProps)
local AGE = table.freeze({ size = 11, lineHeight = 16, color = "text-muted", tabular = true, noWrap = true } :: UiTextProps)
local AVATAR_COLORS: { Color } = { "avatar-orange", "avatar-yellow", "avatar-cyan", "avatar-green", "avatar-red", "avatar-pink", "avatar-blue", "avatar-purple" }
-- A project's logo in place of its folder initial, cropped to the same 16 pt tile.
local PROJECT_ICON = table.freeze({ w = 16, h = 16, radius = 4, fit = "cover", placeholder = "surface-2" } :: UiImageProps)
-- A Catch up row's age after a 6 pt dot (the accent, or the danger red for a run that failed),
-- and a working row's time after the spinner.
local AGE_DOT = table.freeze({ gap = 6, align = "center" } :: UiBoxProps)
-- What a blocked card waits for, in an outlined box.

local EMPTY = table.freeze({ w = "full", h = 56, center = true } :: UiBoxProps)
local EMPTY_TEXT = table.freeze({ size = 13, color = "text-faint" } :: UiTextProps)
local SEARCH = table.freeze({ key = "inbox-pill-search", w = "full", h = 40, px = 14, gap = 6, align = "center" } :: UiBoxProps)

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

local REPLY = now({
    key = "inbox-pill-reply",
    direction = "col",
    role = "group",
    keys = { "Escape", "ArrowRight" },
    w = "full",
    h = "full",
} :: UiFrameProps)
local BODY = now({ w = "full", pad = 6, scrollY = true, grow = 1, shrink = true, minH = 0 } :: UiBoxProps)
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
-- The typed answer's row, the Search row's height: the button sits 4 pt from the hairline, the
-- card's bottom and its end alike.
local BAR = now({ w = "full", h = 36, pl = 14, pr = 4, gap = 8, align = "center" } :: UiBoxProps)
local ADVANCE = now({ key = "ans-submit-wrap", w = 28, h = 28 } :: UiBoxProps)
-- A permission: what it wants to do, the tool's arguments, and the three answers.
local REQUEST = now({ size = 13, weight = "medium", lineHeight = 18, color = "text-chrome", wrap = true, w = "full", pl = 12, pr = 10, pt = 7, pb = 4, dir = "auto" } :: UiTextProps)
local ARGS_ROW = now({ w = "full", px = 10, pt = 2 } :: UiBoxProps)
local ARGS = now({ w = "full", px = 8, py = 6, gap = 1, radius = 4, border = "border-weak" } :: UiBoxProps)
local ARG = now({ size = 11, lineHeight = 15, color = "text-weak", mono = true, wrap = true, w = "full" } :: UiTextProps)
local FOOTER = now({ w = "full", px = 10, pt = 8, pb = 8, gap = 6, align = "center", justify = "end", wrap = true } :: UiBoxProps)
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
    elseif waits(e) then
        local waiting = env.I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer")
        return `{folder} · {waiting}`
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

-- What a row reads as: its title, what it waits for (or its state), its folder and its age.
local function rowLabel(env: Env, e: model.Entry, title: string): string
    local I18n = env.I18n
    local parts = { title }
    if e.status == "approval" or e.status == "input" then
        table.insert(parts, I18n:T(if e.status == "approval" then "waiting.permission" else "waiting.answer"))
        if e.blocked and e.blocked.text ~= "" then
            table.insert(parts, clip(e.blocked.text, CALLOUT_MAX))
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

local function folderMark(folder: string): ui.Node
    local color = 0
    for i = 1, #folder do
        color = (color * 31 + string.byte(folder, i)) % #AVATAR_COLORS
    end
    local initial = string.upper(string.sub(folder, 1, (utf8.offset(folder, 2) or (#folder + 1)) - 1))
    return ui.box({ w = 16, h = 16, radius = 4, center = true, fill = AVATAR_COLORS[color + 1], border = "avatar-ring" }, {
        ui.text(initial, { size = 11, lineHeight = 14, color = "avatar-text", noWrap = true }),
    })
end

-- The project's logo: the session's project id first, then the closest project directory above it.
-- A known project with no logo (an empty entry) settles it: the directory above may be another
-- project (a parent folder such as ~/Projects with its own logo), and that logo is not this
-- session's, so the walk stops at the first known project root either way.
local function projectSrc(env: Env, e: model.Entry): string?
    local server = e.session.serverId
    local key = model.iconKey(server, e.session.projectId)
    if key and env.projectIcons[key] ~= nil then
        local src = env.projectIcons[key]
        return if src ~= "" then src else nil
    end
    local dir = e.session.directory
    while dir ~= "" do
        local dirId = model.dirKey(server, dir)
        if env.projectIcons[dirId] ~= nil then
            local src = env.projectIcons[dirId]
            return if src ~= "" then src else nil
        end
        local parent = string.match(dir, "^(.*)/[^/]+/?$")
        if parent == nil or parent == dir then
            break
        end
        dir = parent
    end
    return nil
end

local function projectMark(env: Env, e: model.Entry): ui.Node
    local src = projectSrc(env, e)
    local letter = folderMark(model.folder(e.session.directory))
    if src == nil then
        return letter
    end
    return ui.image(with(PROJECT_ICON, { src = src }), letter)
end

local function card(v: View, env: Env, e: model.Entry, active: boolean): ui.Node
    local s = e.session
    local I18n = env.I18n
    local title = if s.title ~= "" then s.title else I18n:T("untitled")
    local blocked = waits(e)
    local words = {
        ui.text(title, TITLE, { maxW = if env.narrow then nil else 360 }),
        ui.text(line(env, e), LINE),
    }
    local wordBox = { grow = 1, shrink = true, minW = 0 }
    local kids: { ui.Node } = {
        ui.box(LIT),
        projectMark(env, e),
        if env.narrow then ui.col(wordBox, words) else ui.row(wordBox, { gap = 6, align = "center" }, words),
    }
    if e.status == "working" then
        local spinner = ui.icon("radar", { size = 12, color = "icon-weak" })
        table.insert(kids, ui.row(AGE_DOT, { spinner, ui.text(elapsed(I18n, env.now - e.since), AGE) }))
    else
        local when = ui.text(age(I18n, env.now - e.since), AGE)
        if blocked or e.unread then
            local dot = ui.box({ w = 6, h = 6, radius = 3, fill = if e.status == "failed" then "status-danger" else "accent" })
            table.insert(kids, ui.row(AGE_DOT, { dot, when }))
        else
            table.insert(kids, when)
        end
    end

    local row = ui.frame(with(CARD, {
        key = `row-{M.key(e)}`,
        h = if env.narrow then 44 else 32,
        fill = if active then "surface-hover" else nil,
        label = rowLabel(env, e, title),
        press = "surface-press",
        onPress = v:Handler(function()
            env.open(e)
        end),
        keys = if blocked then { "ArrowLeft" } else nil,
        onKey = if blocked
            then v:Handler(function()
                env.enterCard(e)
            end)
            else nil,
    }), kids)
    if not blocked then
        return ui.row({ w = "full" }, { row })
    end
    return ui.row({ w = "full", gap = 4, align = "center" }, {
        row,
        ui.button({
            key = `reply-{M.key(e)}`,
            text = I18n:T("reply.open"),
            label = I18n:T("reply.label", { title = title }),
            size = if env.narrow then "large" else "small",
            h = if env.narrow then 44 else nil,
            variant = "ghost",
            onPress = v:Handler(function()
                env.enterCard(e)
            end),
        }),
    })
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

local function replyPage(v: View, env: Env, e: model.Entry): ui.Node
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
    local title = if e.session.title ~= "" then e.session.title else I18n:T("untitled")
    local parts: { ui.Node } = {
        ui.row(SEARCH, { key = "inbox-reply-header", h = if env.narrow then 48 else 40 }, {
            ui.button({
                key = "inbox-reply-back",
                text = I18n:T("reply.back"),
                variant = "ghost",
                size = if env.narrow then "large" else "small",
                h = if env.narrow then 44 else nil,
                onPress = v:Handler(function()
                    env.leaveCard(e)
                end),
            }),
            ui.text(title, TITLE),
        }),
        ui.divider({ color = "border-weak" }),
        ui.col(BODY, kids),
    }
    if #foot > 0 then
        -- The typed answer sits under a hairline as the Search row does; the permission's
        -- answers sit under the request without one.
        if b and b.kind == "question" then
            table.insert(parts, ui.divider(now({})))
        end
        for _, node in foot do
            table.insert(parts, node)
        end
    end
    return ui.frame(with(REPLY, {
        label = I18n:T("reply.label", { title = title }),
        onKey = v:Handler(function()
            env.leaveCard(e)
        end),
    }), parts)
end

function M.render(v: View, env: Env): ui.Node
    if env.replying then
        return replyPage(v, env, env.replying)
    end
    local I18n = env.I18n
    local sec = env.sections
    local rows: { ui.Node } = {}
    local highlightFirst = env.search:Focused()

    -- limit is nil for every row; Recent draws only its newest slice. count hides the
    -- section's number where the drawn rows are fewer than the matches.
    local function group(id: string, title: string, entries: { model.Entry }, limit: number?, count: boolean)
        local shown: { model.Entry } = {}
        for _, e in entries do
            if model.matches(e, env.query) then
                table.insert(shown, e)
            end
        end
        if #shown == 0 then
            return
        end
        local header: { ui.Node } = { ui.text(title, GROUP_TEXT) }
        if count then
            table.insert(header, ui.text(tostring(#shown), GROUP_TEXT))
        end
        table.insert(rows, ui.row(GROUP, { key = `group-{id}` }, header))
        local drawn = if limit and limit > 0 then math.min(#shown, limit) else #shown
        for i = 1, drawn do
            table.insert(rows, card(v, env, shown[i], highlightFirst))
            highlightFirst = false
        end
    end

    group("catchup", I18n:T("section.catchup"), sec.needs, nil, true)
    group("working", I18n:T("section.working"), sec.working, nil, true)
    group("recent", I18n:T("section.recent"), sec.recent, model.RECENT_LIMIT, false)
    if #rows == 0 then
        table.insert(rows, ui.box(EMPTY, { ui.text(I18n:T(if env.query ~= "" then "search.empty" else "empty"), EMPTY_TEXT) }))
    end

    local search = ui.row(SEARCH, { h = if env.narrow then 44 else 40 }, {
        ui.icon("magnifying-glass", { size = 16, color = "icon-weak" }),
        ui.field({
            key = "inbox-search-field",
            editor = env.search,
            -- ↓ and ↑ to the first and last row (the editor's `KeyPressed`).
            keys = { "ArrowDown", "ArrowUp" },
            placeholder = I18n:T("search"),
            variant = "bare",
            label = I18n:T("search"),
            grow = 1,
            shrink = true,
            minW = 0,
        }),
    })
    return ui.col({ key = "inbox-pill-root", w = "full", h = "full" }, {
        search,
        ui.divider({ color = "border-weak" }),
        ui.frame(LIST, rows),
    })
end

return M

--!strict
-- The popover's card: Needs attention, Working and Recent, each row a session that a click
-- opens in its tab. Drawn with the app's semantic tokens, so it follows the theme.

local ui = require("@opencode/ui")
local model = require("./model")

export type Env = {
    I18n: I18nService,
    sections: model.Sections,
    -- The open session's id and its parent's, so a subagent's root reads as open too.
    routed: { [string]: boolean },
    now: number,
    expanded: boolean,
    limit: number,
    open: (entry: model.Entry) -> (),
    toggleMore: () -> (),
}

local CARD = table.freeze({
    key = "inbox-pill-card",
    w = 340,
    pad = 4,
    radius = 8,
    fill = "surface-1",
    shadow = "floating",
    clip = true,
} :: UiBoxProps)
local HEADER = table.freeze({ w = "full", minH = 32, px = 10, gap = 6, align = "center" } :: UiBoxProps)
local HEADER_TEXT = table.freeze({ size = 13, weight = "medium", color = "text-chrome", noWrap = true } :: UiTextProps)
local LIST = table.freeze({
    key = "inbox-pill-list",
    direction = "col",
    role = "list",
    focusGroup = true,
    w = "full",
    maxH = 460,
    scrollY = true,
} :: UiFrameProps)
local SECTION = table.freeze({ w = "full", px = 10, pt = 10, pb = 4, gap = 6, align = "center" } :: UiBoxProps)
local SECTION_TEXT = table.freeze({ size = 12, weight = "medium", color = "text-faint", noWrap = true } :: UiTextProps)
local COUNT_TEXT = table.freeze({ size = 12, color = "text-faint", tabular = true, noWrap = true } :: UiTextProps)
local ROW = table.freeze({
    w = "full",
    minH = 40,
    px = 10,
    py = 5,
    gap = 10,
    align = "center",
    radius = 6,
    role = "button",
    hover = "surface-hover",
    press = "surface-press",
    hoverTransition = "instant",
} :: UiBoxProps)
local TEXTS = table.freeze({ grow = 1, shrink = true, minW = 0, gap = 1 } :: UiBoxProps)
local TITLE = table.freeze({
    size = 13,
    weight = "medium",
    color = "text-chrome",
    noWrap = true,
    truncate = true,
    dir = "auto",
} :: UiTextProps)
local LINE = table.freeze({ size = 12, color = "text-weak", noWrap = true, truncate = true } :: UiTextProps)
local AGE = table.freeze({ size = 12, color = "text-faint", tabular = true, noWrap = true } :: UiTextProps)
local GLYPH = table.freeze({ w = 16, h = 16, center = true } :: UiBoxProps)
local DOT_WAITING = table.freeze({ w = 8, h = 8, radius = 4, fill = "status-warning" } :: UiBoxProps)
local DOT_FAILED = table.freeze({ w = 8, h = 8, radius = 4, fill = "status-danger" } :: UiBoxProps)
local DOT_IDLE = table.freeze({ w = 6, h = 6, radius = 3, fill = "border-strong" } :: UiBoxProps)
local LOADER = table.freeze({ size = 14 } :: UiLoaderProps)
local MORE = table.freeze({
    key = "inbox-pill-more",
    w = "full",
    minH = 32,
    px = 10,
    align = "center",
    radius = 6,
    role = "button",
    hover = "surface-hover",
    press = "surface-press",
    hoverTransition = "instant",
} :: UiBoxProps)
local MORE_TEXT = table.freeze({ size = 13, color = "text-weak", noWrap = true } :: UiTextProps)
local EMPTY = table.freeze({ w = "full", px = 10, py = 18, center = true } :: UiBoxProps)
local EMPTY_TEXT = table.freeze({ size = 13, color = "text-faint" } :: UiTextProps)

local M = {}

-- "now" under a minute, then minutes, hours and days, as the built-in Inbox writes ages.
local function age(I18n: I18nService, since: number, now: number): string
    local s = math.max(0, math.floor((now - since) / 1000))
    if s < 60 then
        return I18n:T("age.now")
    elseif s < 3600 then
        return I18n:T("age.minutes", { count = math.floor(s / 60) })
    elseif s < 86400 then
        return I18n:T("age.hours", { count = math.floor(s / 3600) })
    end
    return I18n:T("age.days", { count = math.floor(s / 86400) })
end

local function glyph(status: model.Status): ui.Node
    local inner = if status == "working"
        then ui.loader(LOADER)
        elseif status == "approval" or status == "input" then ui.box(DOT_WAITING)
        elseif status == "failed" then ui.box(DOT_FAILED)
        else ui.box(DOT_IDLE)
    return ui.box(GLYPH, { inner })
end

local function line(env: Env, e: model.Entry): string
    local folder = model.folder(e.session.directory)
    if e.status == "approval" then
        return `{env.I18n:T("status.approval")} · {folder}`
    elseif e.status == "input" then
        return `{env.I18n:T("status.input")} · {folder}`
    elseif e.status == "failed" then
        return `{env.I18n:T("status.failed")} · {folder}`
    end
    return folder
end

local function row(v: View, env: Env, e: model.Entry): ui.Node
    local s = e.session
    local title = if s.title ~= "" then s.title else env.I18n:T("untitled")
    local children: { ui.Node } = {
        glyph(e.status),
        ui.col(TEXTS, {
            ui.text(title, TITLE),
            ui.text(line(env, e), LINE),
        }),
    }
    if e.status ~= "working" then
        table.insert(children, ui.text(age(env.I18n, e.since, env.now), AGE))
    end
    return ui.row(ROW, {
        key = `row-{s.serverId}-{s.id}`,
        label = title,
        selected = env.routed[s.id] == true,
        onPress = v:Handler(function()
            env.open(e)
        end),
    }, children)
end

local function section(
    v: View,
    env: Env,
    id: string,
    title: string,
    entries: { model.Entry },
    total: number,
    out: { ui.Node }
)
    if #entries == 0 then
        return
    end
    table.insert(
        out,
        ui.row(SECTION, { key = `section-{id}` }, {
            ui.text(title, SECTION_TEXT),
            ui.text(tostring(total), COUNT_TEXT),
        })
    )
    for _, e in entries do
        table.insert(out, row(v, env, e))
    end
end

function M.render(v: View, env: Env): ui.Node
    local I18n = env.I18n
    local sec = env.sections
    local rows: { ui.Node } = {}
    section(v, env, "needs", I18n:T("section.needs"), sec.needs, #sec.needs, rows)
    section(v, env, "working", I18n:T("section.working"), sec.working, #sec.working, rows)

    local recent = sec.recent
    if not env.expanded and #recent > env.limit then
        local shown = {}
        for i = 1, env.limit do
            shown[i] = recent[i]
        end
        recent = shown
    end
    section(v, env, "recent", I18n:T("section.recent"), recent, sec.recentTotal, rows)
    if sec.recentTotal > env.limit then
        table.insert(
            rows,
            ui.row(MORE, {
                label = I18n:T(if env.expanded then "less" else "more"),
                onPress = v:Handler(function()
                    env.toggleMore()
                end),
            }, {
                ui.text(I18n:T(if env.expanded then "less" else "more"), MORE_TEXT),
            })
        )
    end

    if #rows == 0 then
        table.insert(rows, ui.box(EMPTY, { ui.text(I18n:T("empty"), EMPTY_TEXT) }))
    end

    return ui.col(CARD, { role = "group", label = I18n:T("inbox") }, {
        ui.row(HEADER, { ui.text(I18n:T("inbox"), HEADER_TEXT) }),
        ui.frame(LIST, rows),
    })
end

return M

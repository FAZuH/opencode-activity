--!strict
-- Inbox pill: the Inbox layout's session list, in the Top tabs layout. A button at the titlebar's
-- end (or ⌘L) opens a popover with the sessions that are blocked on you (a permission or a
-- question), the ones working, and the recent ones, a dot marking those that finished while you
-- weren't looking; a click opens the session in its tab, and resting on a card shows its context.
--
-- Plugins can only add titlebar items at the titlebar's trailing end, so the button sits there
-- rather than beside Home, Search and Automations, which the app draws itself. The host draws a
-- titlebar item as a tinted pill with a label, so the plugin draws its own button instead, in
-- the window overlay, styled as the titlebar's nav buttons (`nav_button`: 36 x 28, a 16 pt icon
-- in icon-weak, the hover and pressed washes). The titlebar item stays, with no label, under the
-- button: it keeps the tab strip from running under it.

-- Keyboard: the popover opens on Filter; ↓ and ↑ go to the first and last row, the list is one Tab
-- stop that ↑ ↓ Home End move through and Return opens, ← on a blocked row goes into its reply
-- card (its answers take ↑ ↓ and Space or Return, Tab reaches the typed answer and Send), and
-- Escape or → goes back to the row.
local plugin = require("@opencode/plugin")
local ui = require("@opencode/ui")
local model = require("@self/model")
local view = require("@self/view")
local hover = require("@self/hover")
local reply = require("@self/reply")

local ITEM = "inbox"
local POPOVER = "inbox"
-- The button's key, which the popover hangs from.
local TRIGGER = "inbox-pill-trigger"
-- Where the titlebar's nav buttons sit: 8 down, 28 tall.
local TOP = 8
-- From the window's end to the button, so it centers on the titlebar item's 20 pt circle: 24 in,
-- or 8 in a narrow window (`titlebar.rs`).
local END = 16
local END_NARROW = 0
-- The app's own server's live sessions (not archived) read for which still exist, their read
-- marks and run starts.
local READ_LIMIT = 500
-- The most folders asked for pending questions and permissions per read.
local MAX_DIRS = 40
-- Fields for typed answers on the reply card: one per question that takes one, reused across cards.
local ANSWER_FIELDS = 6
-- How long a burst of server events settles before the plugin reads again.
local SETTLE = 0.4
-- The server events that change what a card shows.
local EVENTS = {
    "session.created",
    "session.deleted",
    "session.archived",
    "session.unarchived",
    "session.idle",
    "session.viewed",
    "session.execution.",
    "permission.",
    "form.",
}

type ReadState = "idle" | "running" | "again"

-- A reply on its way to the server: `choice` is what was pressed (a decision, an option, submit
-- or dismiss), so its control shows the spinner.
type Sending = { kind: "idle" } | { kind: "sending", id: string, choice: string, attempt: number }

local function num(v: any): number?
    return if type(v) == "number" then v else nil
end

local function str(v: any): string?
    return if type(v) == "string" and v ~= "" then v else nil
end

return plugin.defineWindow(function(ctx)
    local Sessions = ctx:GetService("Sessions")
    local Servers = ctx:GetService("Servers")
    local Server = ctx:GetService("Server")
    local Popover = ctx:GetService("Popover")
    local Tabs = ctx:GetService("Tabs")
    local I18n = ctx:GetService("I18n")
    local System = ctx:GetService("System")
    local Theme = ctx:GetService("Theme")
    local Store = ctx:GetService("Store")
    local Layout = ctx:GetService("Layout")
    local Commands = ctx:GetService("Commands")
    local Dialog = ctx:GetService("Dialog")
    local Toast = ctx:GetService("Toast")

    local changed = ctx:CreateSignal()
    local filter = ctx:CreateEditor()
    local answers: { Editor } = {}
    for i = 1, ANSWER_FIELDS do
        answers[i] = ctx:CreateEditor()
    end
    -- One field holds the keyboard at a time. A plugin field keeps claiming focus while its editor
    -- says it's focused, so a field taking focus clears the others' (else Filter takes it back).
    local editors: { Editor } = { filter }
    for _, field in answers do
        table.insert(editors, field)
    end
    -- The field that last took the keyboard, which a press on the reply card off its controls
    -- gives it back to.
    local lastFocused: Editor = filter
    local function focusOnly(target: Editor)
        for _, field in editors do
            if field ~= target and field:Focused() then
                field:Blur()
            end
        end
        if not target:Focused() then
            target:Focus()
        end
    end
    for _, field in editors do
        field.FocusChanged:Connect(function(on: boolean)
            if on then
                lastFocused = field
                focusOnly(field)
            end
            -- Draw again: a field takes the keyboard as it draws with its editor focused, and the
            -- popover's memo would otherwise keep the old draw, leaving the keyboard in Filter.
            changed:Fire()
        end)
    end

    local sections = model.empty()
    local extra = model.emptyExtra()
    -- Requests answered from here, by id, with when: a read that began before the answer landed
    -- still lists them, and mustn't put them back.
    local replied: { [string]: number } = {}
    local digest = ""
    -- Which blocked session's reply card shows beside the list (`hover.luau`), and where.
    local hoverState = hover.initial
    -- The pointer is over the list (its rows, titles and gaps), from the list's own hover.
    local pointerInList = false
    local frozenTop: { key: string, top: number }? = nil
    local hoverStep: (event: hover.Event) -> ()
    hoverStep = function(event)
        local before = hover.shown(hoverState)
        local next, effects = hover.step(hoverState, event)
        hoverState = next
        -- Another card (or none): the typed answers were the last card's, and it shows anew.
        if hover.shown(hoverState) ~= before then
            frozenTop = nil
            for _, field in answers do
                if field:Text() ~= "" then
                    field:SetText("")
                end
            end
        end
        for _, effect in effects do
            if effect.type == "redraw" then
                changed:Fire()
            else
                local token = effect.token
                task.delay(effect.seconds, function()
                    hoverStep({ type = "timer", token = token })
                end)
            end
        end
    end

    local function routed(): { [string]: boolean }
        local ids: { [string]: boolean } = {}
        local current = Sessions:Routed()
        if current then
            ids[current.id] = true
            if current.parentId then
                ids[current.parentId] = true
            end
        end
        return ids
    end

    -- Sorts the sessions again. The button redraws when its counts change; an open popover on
    -- any change, so titles and states stay current.
    local function recompute(force: boolean?)
        extra.routed = routed()
        local nextSections = model.sections(Sessions:List({ server = "*" }), extra)
        local nextDigest = model.digest(nextSections)
        sections = nextSections
        if force or nextDigest ~= digest or Popover:IsOpen(POPOVER) then
            digest = nextDigest
            changed:Fire()
        end
    end

    -- Sessions change in bursts while a turn streams: sort them at most every 250 ms.
    local queued = false
    local function soon()
        if queued then
            return
        end
        queued = true
        task.delay(0.25, function()
            queued = false
            recompute()
        end)
    end
    Sessions.Changed:Connect(soon)
    Sessions.RoutedChanged:Connect(soon)
    Servers.Changed:Connect(soon)

    ---------------------------------------------------------------------------------------------
    -- What the app's own server adds: each session's read mark and run start, and what each
    -- blocked session waits for.

    local function get(path: string): any?
        local res = Server:RequestAsync("GET", "local:" .. path)
        return if res.ok then res.json else nil
    end

    local function location(directory: string): string
        return `?location%5Bdirectory%5D={Server:EncodeUri(directory)}`
    end

    -- `permission.asked`'s request, as Rune's dock reads it (`opencode-kit` `parse_permission`): its
    -- message, else the action and what it acts on, and the tool's arguments as `key: value` lines.
    local function permissionOf(item: any): model.Permission?
        if str(item.id) == nil then
            return nil
        end
        local resources = if type(item.resources) == "table" then table.concat(item.resources, ", ") else ""
        local action = str(item.action) or ""
        local text = str(item.message) or (if resources ~= "" then `{action}: {resources}` else action)
        local input: { string } = {}
        local args = type(item.metadata) == "table" and item.metadata.input
        if type(args) == "table" then
            for k, v in args do
                if type(k) == "string" then
                    table.insert(input, `{k}: {if type(v) == "string" then v else tostring(v)}`)
                end
            end
            table.sort(input)
        end
        return { kind = "permission", id = item.id, sessionId = item.sessionID, text = text, input = input }
    end

    -- A pending form, as Rune's dock reads it (`parse_form`): its shown fields, each a short
    -- header (`title`) over the question (`description`), with its options.
    local function questionOf(item: any): model.Question?
        if str(item.id) == nil or (type(item.state) == "table" and item.state.status ~= nil and item.state.status ~= "pending") then
            return nil
        end
        local fields: { model.Field } = {}
        for _, f in (if type(item.fields) == "table" then item.fields else {}) do
            if type(f) ~= "table" or f.hidden == true or f.type == "external" or str(f.key) == nil then
                continue
            end
            local options: { model.Option } = {}
            for _, o in (if type(f.options) == "table" then f.options else {}) do
                if type(o) == "table" and (str(o.value) or str(o.label)) then
                    local value = str(o.value) or str(o.label) :: string
                    table.insert(options, { value = value, label = str(o.label) or value, description = str(o.description) })
                elseif type(o) == "string" then
                    table.insert(options, { value = o, label = o })
                end
            end
            local kind = if f.type == "boolean" then "boolean"
                elseif f.type == "number" or f.type == "integer" then "number"
                elseif f.type == "multiselect" then "multi"
                else "text"
            table.insert(fields, {
                key = f.key,
                title = str(f.title) or "",
                description = str(f.description) or "",
                kind = kind,
                options = options,
                custom = f.custom == true,
                required = f.required == true,
            })
        end
        local first = fields[1]
        local text = (first and (if first.description ~= "" then first.description else first.title)) or str(item.title) or ""
        return { kind = "question", id = item.id, sessionId = item.sessionID, title = str(item.title) or "", text = text, fields = fields }
    end

    local function readOnce()
        local at = System:Now()
        local json = get(`/api/session?limit={READ_LIMIT}&order=desc&archived=false`)
        if type(json) ~= "table" or type(json.data) ~= "table" then
            return
        end
        local reads: { [string]: model.Read } = {}
        local parents: { [string]: string } = {}
        local ids: { [string]: boolean } = {}
        local cutoff = math.huge
        for _, s in json.data do
            if type(s) == "table" and type(s.id) == "string" then
                local t = if type(s.time) == "table" then s.time else {}
                ids[s.id] = true
                cutoff = math.min(cutoff, num(t.updated) or cutoff)
                reads[s.id] = { idle = num(t.idle), viewed = num(t.viewed), busy = num(t.busy) }
                if type(s.parentID) == "string" then
                    parents[s.id] = s.parentID
                end
            end
        end
        extra.reads = reads
        extra.live = { ids = ids, at = at, complete = #json.data < READ_LIMIT, cutoff = if cutoff == math.huge then 0 else cutoff }
        recompute()

        -- Up a session's parents to its family's root.
        local function rootOf(id: string): string
            local cur = id
            for _ = 1, 32 do
                local parent = parents[cur]
                if parent == nil then
                    local s = Sessions:Get(cur)
                    parent = s and s.parentId
                end
                if parent == nil then
                    return cur
                end
                cur = parent
            end
            return cur
        end

        -- The folders to ask for pending questions and permissions: every folder a recent root
        -- session of the app's own server works in, newest first, and any the app already knows
        -- has a session waiting.
        local blocked: { [string]: model.Blocked } = {}
        local dirs: { string } = {}
        local seen: { [string]: boolean } = {}
        local function want(dir: any)
            if type(dir) == "string" and dir ~= "" and not seen[dir] and #dirs < MAX_DIRS then
                seen[dir] = true
                table.insert(dirs, dir)
            end
        end
        for _, e in sections.needs do
            if e.session.serverId == "local" then
                want(e.session.directory)
            end
        end
        for _, s in json.data do
            if type(s) == "table" and s.parentID == nil and type(s.location) == "table" then
                want(s.location.directory)
            end
        end
        -- Every folder at once: one at a time, a read takes seconds and Blocked lags behind.
        local left = #dirs
        for _, dir in dirs do
            task.spawn(function()
                pcall(function()
                    local perms = get("/api/permission/request" .. location(dir))
                    if type(perms) == "table" and type(perms.data) == "table" then
                        for _, item in perms.data do
                            if type(item) == "table" and type(item.sessionID) == "string" then
                                local root = rootOf(item.sessionID)
                                if not replied[item.id] then
                                    blocked[root] = blocked[root] or permissionOf(item)
                                end
                            end
                        end
                    end
                    local forms = get("/api/form" .. location(dir))
                    if type(forms) == "table" and type(forms.data) == "table" then
                        for _, item in forms.data do
                            if type(item) == "table" and type(item.sessionID) == "string" then
                                local root = rootOf(item.sessionID)
                                if not replied[item.id] then
                                    blocked[root] = blocked[root] or questionOf(item)
                                end
                            end
                        end
                    end
                end)
                left -= 1
            end)
        end
        while left > 0 do
            task.wait(0.02)
        end
        extra.blocked = blocked
        recompute()
    end

    -- One read at a time: a read asked for while one runs runs once more after it.
    local reading: ReadState = "idle"
    local function read()
        if reading ~= "idle" then
            reading = "again"
            return
        end
        reading = "running"
        task.spawn(function()
            while true do
                reading = "running"
                pcall(readOnce)
                if reading ~= "again" then
                    break
                end
            end
            reading = "idle"
            recompute(true)
        end)
    end

    -- A burst of the server's events reads once, `SETTLE` after the first.
    local settling = false
    local function readSoon()
        if settling then
            return
        end
        settling = true
        task.delay(SETTLE, function()
            settling = false
            read()
        end)
    end
    for _, prefix in EVENTS do
        Server:OnEvent(prefix):Connect(function(event: ServerEvent)
            if event.serverId == "local" then
                readSoon()
            end
        end)
    end

    ---------------------------------------------------------------------------------------------
    -- The popover.

    -- While the popover shows, its ages tick.
    local ticking = false
    local function tick()
        if ticking then
            return
        end
        ticking = true
        task.spawn(function()
            local since = 0
            while true do
                task.wait(1)
                if not Popover:IsOpen(POPOVER) then
                    break
                end
                since += 1
                -- Every second while a run under a minute old shows its seconds, else every 20.
                local fresh = false
                local now = System:Now()
                for _, e in sections.working do
                    if now - e.since < 60000 then
                        fresh = true
                        break
                    end
                end
                if fresh or since >= 20 then
                    since = 0
                    changed:Fire()
                end
            end
            ticking = false
        end)
    end

    local function toggle()
        local opening = not Popover:IsOpen(POPOVER)
        hoverStep({ type = "reset" })
        if opening then
            filter:SetText("")
            recompute(true)
            read()
        end
        Popover:Toggle({
            id = POPOVER,
            anchorKey = TRIGGER,
            triggerKey = TRIGGER,
            side = "bottom",
            align = "end",
            gap = 6,
        })
        if opening then
            tick()
            task.defer(function()
                filter:Focus()
            end)
        end
    end

    local function open(e: model.Entry)
        hoverStep({ type = "reset" })
        Tabs:Open({ server = e.session.serverId, sessionId = e.session.id })
        Popover:Close()
    end

    local function query(): string
        local text = string.lower(filter:Text())
        return (string.gsub(text, "^%s+", ""))
    end

    -- The rows the filter leaves, in order.
    local function visible(): { model.Entry }
        local q = query()
        local out: { model.Entry } = {}
        for _, group in { sections.needs, sections.working, sections.recent } do
            for _, e in group do
                if model.matches(e, q) then
                    table.insert(out, e)
                end
            end
        end
        return out
    end

    -- The first card the filter leaves, for Enter.
    local function first(): model.Entry?
        local q = query()
        for _, group in { sections.needs, sections.working, sections.recent } do
            for _, e in group do
                if model.matches(e, q) then
                    return e
                end
            end
        end
        return nil
    end

    filter.Changed:Connect(function()
        hoverStep({ type = "reset" })
        changed:Fire()
    end)
    -- ↓ from Filter to the first row, ↑ to the last (Filter sits under the list); from there the
    -- list's focus group moves between rows.
    local function focusRow(e: model.Entry)
        Layout:Focus(`row-{view.key(e)}`)
    end
    filter.KeyPressed:Connect(function(name: string)
        local rows = visible()
        local e = if name == "ArrowDown" then rows[1] elseif name == "ArrowUp" then rows[#rows] else nil
        if e then
            focusRow(e)
        end
    end)
    filter.Submitted:Connect(function()
        local e = first()
        if e then
            open(e)
        end
    end)

    local function serverName(key: string): string
        for _, s in Servers:List() do
            if s.key == key and not s.isLocal then
                return s.name
            end
        end
        -- The app's own server, as its picker names it.
        return I18n:T("server.this")
    end

    ---------------------------------------------------------------------------------------------
    -- Replying from the reply card, as Rune's own dock replies (`opencode-kit` `reply_form`,
    -- `reply_permission`, `cancel_form`).

    -- Picks so far, and the question showing, by form id.
    local drafts: { [string]: reply.Draft } = {}
    local tabs: { [string]: number } = {}

    local function tabOf(b: model.Question): number
        return math.clamp(tabs[b.id] or 1, 1, math.max(1, #b.fields))
    end

    local function setTab(b: model.Question, tab: number)
        tabs[b.id] = math.clamp(tab, 1, math.max(1, #b.fields))
        changed:Fire()
    end

    -- The answer field of question `f`: one per question that takes typing, in order.
    local function typedIndex(b: model.Question, f: model.Field): number
        local i = 0
        for _, g in b.fields do
            if reply.typable(g) then
                i += 1
            end
            if g == f then
                return i
            end
        end
        return i
    end
    local sending: Sending = { kind = "idle" }
    local attempts = 0

    -- The typed answers of form `b`'s questions, from the fields, in order.
    local function draftOf(b: model.Question): reply.Draft
        local draft = drafts[b.id]
        if draft == nil then
            draft = reply.emptyDraft()
            drafts[b.id] = draft
        end
        local i = 0
        for _, f in b.fields do
            if reply.typable(f) then
                i += 1
                local field = answers[i]
                draft.typed[f.key] = if field then field:Text() else nil
            end
        end
        return draft
    end

    local function send(id: string, choice: string, method: HttpMethod, path: string, body: any?)
        if sending.kind == "sending" then
            return
        end
        attempts += 1
        local attempt = attempts
        sending = { kind = "sending", id = id, choice = choice, attempt = attempt }
        changed:Fire()
        task.spawn(function()
            local res = Server:RequestAsync(method, "local:" .. path, body)
            if sending.kind ~= "sending" or sending.attempt ~= attempt then
                return
            end
            sending = { kind = "idle" }
            if res.ok then
                drafts[id] = nil
                tabs[id] = nil
                hoverStep({ type = "reset" })
                -- It's answered: out of Blocked now, not after the next read.
                replied[id] = System:Now()
                task.delay(30, function()
                    replied[id] = nil
                end)
                for root, blocked in extra.blocked do
                    if blocked.id == id then
                        extra.blocked[root] = nil
                    end
                end
                recompute(true)
                read()
            else
                Toast:Show({ title = I18n:T("reply.failed"), description = res.error or `HTTP {res.status}`, variant = "error" })
            end
            changed:Fire()
        end)
    end

    local function formPath(b: model.Question): string
        return `/api/session/{Server:EncodeUri(b.sessionId)}/form/{Server:EncodeUri(b.id)}`
    end

    local function submit(b: model.Question)
        local answer = reply.answer(b.fields, draftOf(b))
        if answer then
            send(b.id, "submit", "POST", formPath(b) .. "/reply", { answer = answer })
        end
    end

    -- Defined with the keyboard's card handling below: the question moved on, so its answers take
    -- the keyboard if it was in the card.
    local followCard: (b: model.Question) -> ()

    local function pick(b: model.Question, f: model.Field, value: string)
        if sending.kind == "sending" then
            return
        end
        if reply.instant(b) then
            local answer: { [string]: any } = {}
            answer[f.key] = if f.kind == "boolean" then value == "true" else value
            drafts[b.id] = drafts[b.id] or reply.emptyDraft()
            reply.pick(drafts[b.id], f, value)
            send(b.id, `{f.key}={value}`, "POST", formPath(b) .. "/reply", { answer = answer })
            return
        end
        local draft = drafts[b.id] or reply.emptyDraft()
        drafts[b.id] = draft
        reply.pick(draft, f, value)
        -- One answer to pick: on to the next question, as Rune's dock goes on.
        if f.kind ~= "multi" and tabOf(b) < #b.fields then
            tabs[b.id] = tabOf(b) + 1
            followCard(b)
        end
        changed:Fire()
    end

    local function advance(b: model.Question)
        if tabOf(b) < #b.fields then
            setTab(b, tabOf(b) + 1)
            followCard(b)
        else
            submit(b)
        end
    end

    local function answered(b: model.Question, f: model.Field): boolean
        local draft = draftOf(b)
        local typed = draft.typed[f.key]
        return #(draft.picks[f.key] or {}) > 0 or (typed ~= nil and string.match(typed, "%S") ~= nil)
    end

    -- The card shows exactly one form, so Enter in any of its fields submits it when it's answered.
    local function shownQuestion(): model.Question?
        local key = hover.shown(hoverState)
        if key == nil then
            return nil
        end
        for _, e in sections.needs do
            local b = e.blocked
            if view.key(e) == key and b and b.kind == "question" then
                return b
            end
        end
        return nil
    end
    for _, field in answers do
        field.Changed:Connect(function()
            changed:Fire()
        end)
        field.Submitted:Connect(function()
            local b = shownQuestion()
            if b then
                advance(b)
            end
        end)
    end

    -- The keyboard in the reply card: ← on a blocked row opens its card and moves in, to its answers
    -- (or its answer field, or Allow once); Escape or → goes back to the row. While it's in, the card
    -- follows the questions: the next one's answers take the keyboard.
    local keyboardIn: string? = nil
    local function entryOf(key: string): model.Entry?
        for _, e in sections.needs do
            if view.key(e) == key then
                return e
            end
        end
        return nil
    end
    local function focusCard(e: model.Entry)
        local b = e.blocked
        task.delay(0.05, function()
            if keyboardIn ~= view.key(e) then
                return
            end
            if b and b.kind == "permission" then
                Layout:Focus("perm-once")
            elseif b and b.kind == "question" then
                local f = b.fields[tabOf(b)]
                if f and #reply.options(f, I18n) > 0 then
                    Layout:Focus("ans-options")
                elseif f and reply.typable(f) then
                    focusOnly(answers[typedIndex(b, f)])
                else
                    Layout:Focus("inbox-pill-hover")
                end
            else
                Layout:Focus("inbox-pill-hover")
            end
        end)
    end
    local function enterCard(e: model.Entry)
        local key = view.key(e)
        hoverStep({ type = "reset" })
        hoverStep({ type = "entered", key = key, blocked = true })
        hoverStep({ type = "card.entered" })
        keyboardIn = key
        changed:Fire()
        focusCard(e)
    end
    local function leaveCard(e: model.Entry)
        keyboardIn = nil
        hoverStep({ type = "reset" })
        changed:Fire()
        task.delay(0.05, function()
            focusRow(e)
        end)
    end
    -- The question moved on (a pick, Next, a step): its answers take the keyboard if it was in.
    followCard = function(b: model.Question)
        if keyboardIn == nil then
            return
        end
        local e = entryOf(keyboardIn)
        if e and e.blocked and e.blocked.id == b.id then
            focusCard(e)
        end
    end
    for _, field in answers do
        field.KeyPressed:Connect(function(name: string)
            if name == "Escape" then
                local key = hover.shown(hoverState)
                local e = if key then entryOf(key) else nil
                if e then
                    leaveCard(e)
                end
            end
        end)
    end

    -- While an answer is being typed or sent, resting on another row doesn't take the card away.
    local function locked(): boolean
        if sending.kind == "sending" then
            return true
        end
        for _, field in answers do
            if field:Focused() then
                return true
            end
        end
        return false
    end

    ctx:AddPopover({
        id = POPOVER,
        title = I18n:T("inbox"),
        render = function(v, _props)
            local current = Sessions:Routed()
            local h = hover.shown(hoverState)
            local q = query()
            local version = `{changed:Version()}:{current and current.id or ""}:{q}:{h or ""}:{Theme:Current().id}:{Theme:IsDark()}:{I18n:Locale().id}`
            return v:Memo("inbox", version, function()
                return view.render(v, {
                    I18n = I18n,
                    sections = sections,
                    now = System:Now(),
                    query = q,
                    filter = filter,
                    hovered = h,
                    serverName = serverName,
                    open = open,
                    hover = function(e, entered)
                        if entered and keyboardIn ~= nil and keyboardIn ~= view.key(e) and not locked() then
                            keyboardIn = nil
                        end
                        local key = view.key(e)
                        if not entered then
                            hoverStep({ type = "left", key = key, inList = pointerInList })
                        elseif not (hover.held(hoverState) and locked()) then
                            hoverStep({ type = "entered", key = key, blocked = e.status == "approval" or e.status == "input" })
                        end
                    end,
                    hoverList = function(entered)
                        pointerInList = entered
                        if not entered then
                            hoverStep({ type = "list.left" })
                        end
                    end,
                    hoverCard = function(entered)
                        hoverStep(if entered then { type = "card.entered" } else { type = "card.left" })
                    end,
                    dismiss = function()
                        hoverStep({ type = "reset" })
                        Popover:Close()
                    end,
                    answers = answers,
                    tab = tabOf,
                    setTab = setTab,
                    advance = advance,
                    answered = answered,
                    typedIndex = typedIndex,
                    cardTop = function(key, top)
                        local frozen = frozenTop
                        if frozen and frozen.key == key then
                            return frozen.top
                        end
                        frozenTop = { key = key, top = top }
                        return top
                    end,
                    focusAnswer = focusOnly,
                    keepFocus = function(field: Editor?)
                        focusOnly(field or lastFocused)
                        changed:Fire()
                    end,
                    enterCard = enterCard,
                    leaveCard = leaveCard,
                    draft = draftOf,
                    answer = function(b)
                        return reply.answer(b.fields, draftOf(b))
                    end,
                    sending = sending,
                    pick = pick,
                    submit = submit,
                    decide = function(b, decision)
                        send(b.id, decision, "POST", `/api/session/{Server:EncodeUri(b.sessionId)}/permission/{Server:EncodeUri(b.id)}/reply`, { decision = decision })
                    end,
                })
            end)
        end,
    })

    -- Whether the titlebar button shows. Plugins can't read the tab layout, so outside Top tabs it's
    -- hidden from the palette; ⌘L still opens the inbox, beside an unseen anchor where it was.
    local buttonHidden = Store:Value("buttonHidden", false)

    ctx:AddCommand({
        id = "toggle",
        title = I18n:T("command.toggle"),
        description = I18n:T("command.toggle.description"),
        keywords = "inbox blocked attention working recent unread sessions",
        bind = "mod+l",
        run = function()
            toggle()
            return nil
        end,
    })

    ctx:AddCommand({
        id = "button",
        title = I18n:T("command.button"),
        description = I18n:T("command.button.description"),
        keywords = "inbox button titlebar show hide layout tabs sidebar",
        run = function()
            local hide = not buttonHidden:Get()
            buttonHidden:Set(hide)
            Toast:Info(I18n:T(if hide then "button.hidden" else "button.shown"), if hide then I18n:T("button.hidden.description") else nil)
            return nil
        end,
    })

    ---------------------------------------------------------------------------------------------
    -- The titlebar button.

    -- Holds the button's place at the titlebar's end; the button covers it. The overlay draws
    -- above the app's dialogs and their scrim, so while one is open neither shows.
    local item = ctx:AddTitlebarItem({
        id = ITEM,
        show = function()
            if Dialog:AnyOpen() or buttonHidden:Get() then
                return nil
            end
            return { label = "", title = I18n:T("inbox"), icon = "inbox" }
        end,
        run = toggle,
    })

    -- The host reads the item's `show` again only on a refresh: when a dialog opens or closes,
    -- the button's render (which follows dialogs) asks for one.
    local dialogShown = false

    -- The button, over the titlebar item.
    ctx:AddSlot({
        id = "trigger",
        at = "window.overlay",
        render = function(v, _props)
            local dialog = Dialog:AnyOpen()
            if dialog ~= dialogShown then
                dialogShown = dialog
                task.defer(function()
                    item:Refresh()
                end)
            end
            if dialog then
                return nil
            end
            local narrow = Layout:Narrow()
            if buttonHidden:Get() then
                -- No button, but the popover still needs its anchor for ⌘L: an unseen box where the
                -- button was, which presses pass through.
                return ui.box({ pin = { top = TOP, right = if narrow then END_NARROW else END }, w = 36, h = 28 }, {
                    ui.box({ key = TRIGGER, w = 36, h = 28 }),
                })
            end
            local open = Popover:IsOpen(POPOVER)
            local needs, working = #sections.needs, #sections.working
            local keys = Commands:Keybind(`{ctx.id}.toggle`)
            local version = `{open}:{needs}:{working}:{narrow}:{keys or ""}:{Theme:Current().id}:{Theme:IsDark()}:{I18n:Locale().id}`
            return v:Memo("trigger", version, function()
                local title = I18n:T("pill.title", { count = needs, working = working })
                -- An opaque backing in the titlebar's color (the window's deep background, which
                -- bg-weak names) hides the item's circle under the button, whose own hover wash is
                -- translucent.
                return ui.box({ pin = { top = TOP, right = if narrow then END_NARROW else END }, w = 36, h = 28, fill = "bg-weak" }, {
                    ui.row({
                        key = TRIGGER,
                        role = "button",
                        label = title,
                        help = if keys then `{I18n:T("inbox")}  {keys}` else I18n:T("inbox"),
                        w = 36,
                        h = 28,
                        center = true,
                        radius = 6,
                        hover = "surface-hover",
                        press = "surface-press",
                        hoverTransition = "instant",
                        fill = if open then "surface-press" else nil,
                        onPress = v:Handler(toggle),
                    }, {
                        ui.icon("inbox", { size = 16, color = if open then "icon-base" else "icon-weak" }),
                        -- Something to catch up on (blocked or unread): a dot on the icon's corner,
                        -- ringed in the titlebar's color so it reads apart from the tray.
                        if needs > 0
                            then ui.box({ key = "inbox-pill-dot", pin = { top = 3, right = 7 }, w = 9, h = 9, radius = 4.5, fill = "accent", border = "bg-weak", borderWidth = 1.5 })
                            else nil,
                    }),
                })
            end)
        end,
    })

    -- Shown or hidden from the palette (or another window): the titlebar keeps or frees its room.
    buttonHidden.Changed:Connect(function()
        item:Refresh()
        changed:Fire()
    end)

    task.defer(function()
        recompute(true)
        read()
    end)
end)
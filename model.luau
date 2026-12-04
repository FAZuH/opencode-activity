--!strict
-- The Inbox's groups, from the sessions the app holds: every root session of every connected
-- server, sorted by what it needs from you. It mirrors the built-in Inbox layout's rules
-- (`session/inbox/model.rs`) as far as the plugin API reaches: a permission or a question
-- anywhere in a session's subagent family blocks it, and a blocked session or one that finished
-- since anyone looked (unread) is in Catch up; a running family is in Working, and the rest is
-- Recent, newest first. What a blocked session waits for comes from the server (`Extra`), and
-- so does which sessions are archived or deleted, which never show.

export type Status = "approval" | "input" | "working" | "failed" | "unread" | "idle"

-- One choice of a question's field.
export type Option = { value: string, label: string, description: string? }

-- One question of a form: `title` is its short header, `description` the question itself.
export type Field = {
    key: string,
    title: string,
    description: string,
    kind: "text" | "number" | "boolean" | "multi",
    options: { Option },
    -- It takes a typed answer beside its options.
    custom: boolean,
    required: boolean,
}

-- A pending form (the question tool's), on `sessionId`: the session that asked, maybe a subagent's.
export type Question = { kind: "question", id: string, sessionId: string, title: string, text: string, fields: { Field } }

-- A pending permission request: `text` says what it wants to do, `input` the tool's arguments.
export type Permission = { kind: "permission", id: string, sessionId: string, text: string, input: { string } }

-- What a blocked session waits for.
export type Blocked = Question | Permission

-- What the app's own server says about one of its sessions: when its last run ended, when
-- someone last looked at it, and when its current run started (ms since the Unix epoch).
export type Read = { idle: number?, viewed: number?, busy: number? }

-- The app's own server's sessions that are neither archived nor deleted, as of a read: the app
-- keeps holding sessions after they're archived or deleted, so its list alone can't say.
export type Live = {
    ids: { [string]: boolean },
    -- When the read began: a session made since isn't in it yet.
    at: number,
    -- The read held every live session; else it held those updated since `cutoff` only.
    complete: boolean,
    cutoff: number,
}

export type Extra = {
    -- By session id, the app's own server's sessions only.
    reads: { [string]: Read },
    -- Nil until the first read.
    live: Live?,
    -- By root session id: what each blocked family waits for.
    blocked: { [string]: Blocked },
    -- The open session's id and its parent's: it is being read, so it is never unread.
    routed: { [string]: boolean },
}

export type Entry = {
    session: Session,
    status: Status,
    -- It finished (or failed) since anyone last looked at it.
    unread: boolean,
    -- Milliseconds since the Unix epoch the row's age counts from: when it started waiting, when
    -- its run started (Working), or when it finished.
    since: number,
    -- What it waits for, once read (Blocked only).
    blocked: Blocked?,
}

export type Sections = {
    -- Catch up: the sessions blocked on you, then the ones you haven't seen since they finished.
    needs: { Entry },
    working: { Entry },
    recent: { Entry },
    -- How many of Catch up are unread rather than blocked.
    unread: number,
}

local M = {}

-- How many Recent rows the inbox draws. Older sessions are still reachable by search.
M.RECENT_LIMIT = 50

local function uid(server: string, id: string): string
    return `{server}\0{id}`
end

-- A project's icon, keyed by the server it belongs to and the project's id.
function M.iconKey(server: string, project: string?): string?
    if project == nil or project == "" then
        return nil
    end
    return `{server}\0{project}`
end

function M.dirKey(server: string, directory: string): string
    return M.iconKey(server, "dir:" .. directory) :: string
end

function M.empty(): Sections
    return { needs = {}, working = {}, recent = {}, unread = 0 }
end

function M.emptyExtra(): Extra
    return { reads = {}, blocked = {}, routed = {} }
end

type Family = {
    root: Session,
    approval: boolean,
    input: boolean,
    busy: boolean,
}

-- `list` is every session the app holds, roots and subagents, across servers.
-- An archived or deleted session of the app's own server, as far as the last read knows.
local function gone(s: Session, live: Live?): boolean
    if live == nil or s.serverId ~= "local" or live.ids[s.id] then
        return false
    end
    -- Made after the read (a little slack for the server's clock).
    if (s.created or 0) > live.at - 5000 then
        return false
    end
    return live.complete or (s.updated or s.created or 0) >= live.cutoff
end

function M.sections(list: { Session }, extra: Extra): Sections
    local byUid: { [string]: Session } = {}
    for _, s in list do
        byUid[uid(s.serverId, s.id)] = s
    end

    -- A subagent's root: up its parents while the app holds them.
    local function rootOf(s: Session): Session
        local cur = s
        for _ = 1, 32 do
            local parent = cur.parentId
            if parent == nil then
                break
            end
            local up = byUid[uid(cur.serverId, parent)]
            if up == nil then
                break
            end
            cur = up
        end
        return cur
    end

    local families: { [string]: Family } = {}
    local order: { string } = {}
    for _, s in list do
        local root = rootOf(s)
        -- A subagent whose root the app doesn't hold has no row of its own; an archived or
        -- deleted session has none either.
        if root.parentId == nil and not gone(root, extra.live) then
            local key = uid(root.serverId, root.id)
            local f = families[key]
            if f == nil then
                f = { root = root, approval = false, input = false, busy = false }
                families[key] = f
                table.insert(order, key)
            end
            if s.status == "waiting-permission" then
                f.approval = true
            elseif s.status == "waiting-question" then
                f.input = true
            end
            if s.busy or s.status == "busy" then
                f.busy = true
            end
        end
    end

    local out = M.empty()
    local settled: { Entry } = {}
    -- Finished or failed since anyone last looked: Catch up, after what's blocked.
    local unseen: { Entry } = {}
    for _, key in order do
        local f = families[key]
        local s = f.root
        local updated = s.updated or s.created or 0
        local read = if s.serverId == "local" then extra.reads[s.id] else nil
        local idle = read and read.idle
        local viewed = read and read.viewed
        local unread = idle ~= nil and (viewed == nil or idle > viewed) and not extra.routed[s.id]
        -- What the server has pending counts too: the app marks a session waiting only while a
        -- window has it loaded.
        local pending = if s.serverId == "local" then extra.blocked[s.id] else nil
        local status: Status = if f.approval or (pending and pending.kind == "permission")
            then "approval"
            elseif f.input or (pending and pending.kind == "question") then "input"
            elseif f.busy then "working"
            elseif s.status == "error" then "failed"
            elseif unread then "unread"
            else "idle"
        local busy = read and read.busy
        local since = if status == "working" then (busy or s.created or updated)
            elseif status == "approval" or status == "input" then updated
            else (idle or updated)
        local e: Entry = { session = s, status = status, since = since, unread = unread }
        if status == "approval" or status == "input" then
            e.blocked = if s.serverId == "local" then extra.blocked[s.id] else nil
            table.insert(out.needs, e)
        elseif status == "working" then
            table.insert(out.working, e)
        elseif unread then
            table.insert(unseen, e)
        else
            table.insert(settled, e)
        end
    end

    -- Ties break on the id, so rows never trade places between renders.
    local function older(a: Entry, b: Entry): boolean
        if a.since ~= b.since then
            return a.since < b.since
        end
        return a.session.id < b.session.id
    end
    -- Catch up: what's blocked, the longest waiting first, then what's unread, newest first.
    table.sort(out.needs, older)
    table.sort(unseen, function(a, b)
        return older(b, a)
    end)
    for _, e in unseen do
        table.insert(out.needs, e)
    end
    out.unread = #unseen
    -- Working: in the order runs started, so a busy session's stream of updates doesn't
    -- reshuffle the group.
    table.sort(out.working, older)
    -- Recent: newest first.
    table.sort(settled, function(a, b)
        return older(b, a)
    end)
    out.recent = settled
    return out
end

-- What the titlebar button and a closed dialog care about: the counts, and which sessions wait.
function M.digest(s: Sections): string
    local ids = {}
    for _, e in s.needs do
        table.insert(ids, e.session.id)
    end
    return `{#s.needs}:{#s.working}:{s.unread}:{table.concat(ids, ",")}`
end

-- A folder's last part, for the line under a row's title.
function M.folder(directory: string): string
    local name = string.match(directory, "([^/\\]+)[/\\]*$")
    return name or directory
end

-- Whether `e` matches every word of the lowercased search query: in its title, folder or what it
-- waits for.
function M.matches(e: Entry, query: string): boolean
    if query == "" then
        return true
    end
    local blocked = e.blocked
    local hay = string.lower(`{e.session.title} {M.folder(e.session.directory)} {if blocked then blocked.text else ""}`)
    for word in string.gmatch(query, "%S+") do
        if not string.find(hay, word, 1, true) then
            return false
        end
    end
    return true
end

return M
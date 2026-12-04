// How many Recent rows the inbox draws. Older sessions are still reachable by search.
const RECENT_LIMIT = 50;

// The Inbox's groups, from the sessions the app holds: every root session of every connected
// server, sorted by what it needs from you. It mirrors the built-in Inbox layout's rules
// (`session/inbox/model.rs`) as far as the plugin API reaches: a permission or a question
// anywhere in a session's subagent family blocks it, and a blocked session or one that finished
// since anyone looked (unread) is in Catch up; a running family is in Working, and the rest is
// Recent, newest first. What a blocked session waits for comes from the server (`Extra`), and
// so does which sessions are archived or deleted, which never show.

function uid(server, id) {
    return `${server}\0${id}`;
}

// A project's icon, keyed by the server it belongs to and the project's id.
function iconKey(server, project) {
    return project ? `${server}\0${project}` : null;
}

// A project's icon found by the directory it owns.
function dirKey(server, directory) {
    return iconKey(server, "dir:" + directory);
}

function empty() {
    return { needs: [], working: [], recent: [], unread: 0 };
}

function emptyExtra() {
    return { reads: {}, blocked: {}, routed: {} };
}

// An archived or deleted session of the app's own server, as far as the last read knows.
function gone(s, live) {
    if (live == null || s.serverId !== "local" || live.ids[s.id]) {
        return false;
    }
    // Made after the read (a little slack for the server's clock).
    if ((s.created ?? 0) > live.at - 5000) {
        return false;
    }
    return live.complete || (s.updated ?? s.created ?? 0) >= live.cutoff;
}

function sections(list, extra) {
    const byUid = {};
    for (const s of list) {
        byUid[uid(s.serverId, s.id)] = s;
    }

    // A subagent's root: up its parents while the app holds them.
    function rootOf(s) {
        let cur = s;
        for (let i = 0; i < 32; i++) {
            const parent = cur.parentId;
            if (parent == null) {
                break;
            }
            const up = byUid[uid(cur.serverId, parent)];
            if (up == null) {
                break;
            }
            cur = up;
        }
        return cur;
    }

    const families = {};
    const order = [];
    for (const s of list) {
        const root = rootOf(s);
        // A subagent whose root the app doesn't hold has no row of its own; an archived or
        // deleted session has none either.
        if (root.parentId == null && !gone(root, extra.live)) {
            const key = uid(root.serverId, root.id);
            let f = families[key];
            if (f == null) {
                f = { root, approval: false, input: false, busy: false };
                families[key] = f;
                order.push(key);
            }
            if (s.status === "waiting-permission") {
                f.approval = true;
            } else if (s.status === "waiting-question") {
                f.input = true;
            }
            if (s.busy || s.status === "busy") {
                f.busy = true;
            }
        }
    }

    const out = empty();
    const settled = [];
    // Finished or failed since anyone last looked: Catch up, after what's blocked.
    const unseen = [];
    for (const key of order) {
        const f = families[key];
        const s = f.root;
        const updated = s.updated ?? s.created ?? 0;
        const read = s.serverId === "local" ? extra.reads[s.id] : undefined;
        const idle = read ? read.idle : undefined;
        const viewed = read ? read.viewed : undefined;
        const unread = idle != null && (viewed == null || idle > viewed) && !extra.routed[s.id];
        // What the server has pending counts too: the app marks a session waiting only while a
        // window has it loaded.
        const pending = s.serverId === "local" ? extra.blocked[s.id] : undefined;
        let status;
        if (f.approval || (pending && pending.kind === "permission")) {
            status = "approval";
        } else if (f.input || (pending && pending.kind === "question")) {
            status = "input";
        } else if (f.busy) {
            status = "working";
        } else if (s.status === "error") {
            status = "failed";
        } else if (unread) {
            status = "unread";
        } else {
            status = "idle";
        }
        const busy = read ? read.busy : undefined;
        const since =
            status === "working"
                ? busy ?? s.created ?? updated
                : status === "approval" || status === "input"
                  ? updated
                  : idle ?? updated;
        const e = { session: s, status, since, unread };
        if (status === "approval" || status === "input") {
            e.blocked = s.serverId === "local" ? extra.blocked[s.id] : undefined;
            out.needs.push(e);
        } else if (status === "working") {
            out.working.push(e);
        } else if (unread) {
            unseen.push(e);
        } else {
            settled.push(e);
        }
    }

    // Ties break on the id, so rows never trade places between renders.
    // Array.sort needs a number: true coerces to 1, which reverses the order.
    function byOlder(a, b) {
        if (a.since !== b.since) {
            return a.since - b.since;
        }
        return a.session.id < b.session.id ? -1 : a.session.id > b.session.id ? 1 : 0;
    }
    function byNewer(a, b) {
        if (a.since !== b.since) {
            return b.since - a.since;
        }
        return a.session.id > b.session.id ? -1 : a.session.id < b.session.id ? 1 : 0;
    }
    // Catch up: what's blocked, the longest waiting first, then what's unread, newest first.
    out.needs.sort(byOlder);
    unseen.sort(byNewer);
    for (const e of unseen) {
        out.needs.push(e);
    }
    out.unread = unseen.length;
    // Working: in the order runs started, so a busy session's stream of updates doesn't
    // reshuffle the group.
    out.working.sort(byOlder);
    // Recent: newest first.
    settled.sort(byNewer);
    out.recent = settled;
    return out;
}

// What the header widget and a closed dialog care about: the counts, and which sessions wait.
function digest(s) {
    return `${s.needs.length}:${s.working.length}:${s.unread}:${s.needs.map((e) => e.session.id).join(",")}`;
}

// A folder's last part, for the line under a row's title.
function folder(directory) {
    const m = /([^/\\]+)[/\\]*$/.exec(directory);
    return m ? m[1] : directory;
}

// Whether `e` matches every word of the lowercased search query: in its title, folder or what it
// waits for.
function matches(e, query) {
    if (query === "") {
        return true;
    }
    const blocked = e.blocked;
    const hay = `${e.session.title} ${folder(e.session.directory)} ${blocked ? blocked.text : ""}`.toLowerCase();
    for (const word of query.trim().split(/\s+/)) {
        if (word && !hay.includes(word)) {
            return false;
        }
    }
    return true;
}

module.exports = { empty, emptyExtra, sections, digest, folder, matches, iconKey, dirKey, RECENT_LIMIT };

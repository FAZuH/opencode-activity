// Inbox dialog, using Rune's session picker's search header and compact rows.

const ui = require("@opencode/ui");
const model = require("./model");
const reply = require("./reply");

const CALLOUT_MAX = 84;

const LIST = Object.freeze({
    key: "inbox-pill-list",
    direction: "col",
    role: "list",
    focusGroup: true,
    w: "full",
    px: 6,
    pb: 6,
    gap: 2,
    grow: 1,
    shrink: true,
    minH: 0,
    scrollY: true,
});
const GROUP = Object.freeze({ w: "full", h: 30, pt: 8, px: 8, gap: 6, align: "center" });
const GROUP_TEXT = Object.freeze({ size: 12, lineHeight: 18, color: "text-muted", noWrap: true });

// The lit fill of a row or an answer, under its content: while the pointer is on it, or the
// keyboard is (a focus group draws no focus ring), as Rune's menus light their rows. Its row is a
// hover group, which shows it.
const LIT = Object.freeze({
    key: "lit",
    pin: { top: 0, left: 0, right: 0, bottom: 0 },
    radius: 4,
    fill: "surface-hover",
    revealOnHover: true,
    // Shows and goes at once, as the rest of the reply card does.
    enter: "none",
    exit: "none",
});

// A session's row: a frame, so a blocked one takes ← into its reply card.
const CARD = Object.freeze({
    direction: "row",
    grow: 1,
    shrink: true,
    minW: 0,
    pl: 8,
    pr: 6,
    gap: 8,
    align: "center",
    radius: 6,
    role: "button",
    hoverGroup: true,
    hoverTransition: "instant",
});
const TITLE = Object.freeze({ size: 13, lineHeight: 18, color: "text-chrome", noWrap: true, truncate: true, shrink: true, minW: 0, dir: "auto" });
const LINE = Object.freeze({ size: 13, lineHeight: 18, color: "text-faint", noWrap: true, truncate: true, shrink: true, minW: 0, dir: "auto" });
const AGE = Object.freeze({ size: 11, lineHeight: 16, color: "text-muted", tabular: true, noWrap: true });
const AVATAR_COLORS = ["avatar-orange", "avatar-yellow", "avatar-cyan", "avatar-green", "avatar-red", "avatar-pink", "avatar-blue", "avatar-purple"];
// A project's logo in place of its folder initial, cropped to the same 16 pt tile.
const PROJECT_ICON = Object.freeze({ w: 16, h: 16, radius: 4, fit: "cover", placeholder: "surface-2" });
// A Catch up row's age after a 6 pt dot (the accent, or the danger red for a run that failed),
// and a working row's time after the spinner.
const AGE_DOT = Object.freeze({ gap: 6, align: "center" });

const EMPTY = Object.freeze({ w: "full", h: 56, center: true });
const EMPTY_TEXT = Object.freeze({ size: 13, color: "text-faint" });
const SEARCH = Object.freeze({ key: "inbox-pill-search", w: "full", h: 40, px: 14, gap: 6, align: "center" });

// Rune fades each node in as it appears and out as it goes (its default presence transition),
// every node on its own. The reply card shows, changes and goes at once, so every node in it opts
// out (`enter` and `exit` "none", which Rune's `ui` reads though the plugin types don't list them).
function now(props) {
    return Object.freeze({ ...props, enter: "none", exit: "none" });
}

// A frame's props: its style with this draw's own (a frame takes one props table).
function withStyle(style, props) {
    return { ...style, ...props };
}

const REPLY = now({
    key: "inbox-pill-reply",
    direction: "col",
    role: "group",
    keys: ["Escape", "ArrowRight"],
    w: "full",
    h: "full",
});
const BODY = now({ w: "full", pad: 6, scrollY: true, grow: 1, shrink: true, minH: 0 });
const HEADER = now({ w: "full", pl: 12, pr: 2, pt: 4, pb: 4, gap: 8, align: "start" });
const HEADING = now({ size: 13, weight: "medium", lineHeight: 18, color: "text-chrome", wrap: true, grow: 1, shrink: true, minW: 0, pt: 3, dir: "auto" });
const ACTIONS = now({ gap: 4, align: "center" });
const SEGMENTS = now({ gap: 2, align: "center" });
const SEGMENT = now({ w: 20, h: 20, radius: 4, center: true, role: "button", hover: "surface-hover", hoverTransition: "instant" });
// The answers: one Tab stop, ↑ and ↓ between them, Space or Return to pick.
const OPTIONS = now({ key: "ans-options", direction: "col", w: "full", role: "list", focusGroup: true });
const OPTION = now({ w: "full", minH: 32, pl: 12, pr: 10, py: 6, gap: 10, radius: 4, role: "button", hoverTransition: "instant" });
const MARK_SLOT = now({ w: 16, h: 18, center: true });
const OPTION_TEXTS = now({ grow: 1, shrink: true, minW: 0, gap: 1 });
const LABEL = now({ size: 13, lineHeight: 18, color: "text-chrome", wrap: true, w: "full", dir: "auto" });
const DESC = now({ size: 12, lineHeight: 16, color: "text-weak", wrap: true, w: "full", dir: "auto" });
// The typed answer's row, the Search row's height: the button sits 4 pt from the hairline, the
// card's bottom and its end alike.
const BAR = now({ w: "full", h: 36, pl: 14, pr: 4, gap: 8, align: "center" });
const ADVANCE = now({ key: "ans-submit-wrap", w: 28, h: 28 });
// A permission: what it wants to do, the tool's arguments, and the three answers.
const REQUEST = now({ size: 13, weight: "medium", lineHeight: 18, color: "text-chrome", wrap: true, w: "full", pl: 12, pr: 10, pt: 7, pb: 4, dir: "auto" });
const ARGS_ROW = now({ w: "full", px: 10, pt: 2 });
const ARGS = now({ w: "full", px: 8, py: 6, gap: 1, radius: 4, border: "border-weak" });
const ARG = now({ size: 11, lineHeight: 15, color: "text-weak", mono: true, wrap: true, w: "full" });
const FOOTER = now({ w: "full", px: 10, pt: 8, pb: 8, gap: 6, align: "center", justify: "end", wrap: true });
// The most of a permission's arguments the card lists.
const MAX_ARGS = 8;

function key(e) {
    return `${e.session.serverId}:${e.session.id}`;
}

// "now" under a minute, then minutes, hours and days, as the built-in Inbox writes ages.
function age(I18n, ms) {
    const s = Math.max(0, Math.floor(ms / 1000));
    if (s < 60) {
        return I18n.T("age.now");
    } else if (s < 3600) {
        return I18n.T("age.minutes", { count: Math.floor(s / 60) });
    } else if (s < 86400) {
        return I18n.T("age.hours", { count: Math.floor(s / 3600) });
    }
    return I18n.T("age.days", { count: Math.floor(s / 86400) });
}

function waits(e) {
    return e.status === "approval" || e.status === "input";
}

// How long a run has gone: seconds under a minute, then as an age.
function elapsed(I18n, ms) {
    const s = Math.max(0, Math.floor(ms / 1000));
    if (s < 60) {
        return I18n.T("age.seconds", { count: s });
    }
    return age(I18n, ms);
}

function line(env, e) {
    const folder = model.folder(e.session.directory);
    if (e.status === "failed") {
        return `${env.I18n.T("status.failed")} · ${folder}`;
    } else if (waits(e)) {
        const waiting = env.I18n.T(e.status === "approval" ? "waiting.permission" : "waiting.answer");
        return `${folder} · ${waiting}`;
    }
    return folder;
}

function clip(text, max) {
    const flat = text.replace(/\s+/g, " ");
    const letters = [...flat];
    if (letters.length > max) {
        return letters.slice(0, max).join("") + "…";
    }
    return flat;
}

// What a row reads as: its title, what it waits for (or its state), its folder and its age.
function rowLabel(env, e, title) {
    const I18n = env.I18n;
    const parts = [title];
    if (e.status === "approval" || e.status === "input") {
        parts.push(I18n.T(e.status === "approval" ? "waiting.permission" : "waiting.answer"));
        if (e.blocked && e.blocked.text !== "") {
            parts.push(clip(e.blocked.text, CALLOUT_MAX));
        }
    } else if (e.status === "working") {
        parts.push(I18n.T("badge.working") + " " + elapsed(I18n, env.now - e.since));
    } else if (e.status === "failed") {
        parts.push(I18n.T("badge.failed"));
    } else if (e.unread) {
        parts.push(I18n.T("badge.unread"));
    }
    parts.push(model.folder(e.session.directory));
    if (e.status !== "working") {
        parts.push(age(I18n, env.now - e.since));
    }
    return parts.join(", ");
}

function folderMark(folder) {
    let color = 0;
    for (let i = 0; i < folder.length; i++) {
        color = (color * 31 + folder.charCodeAt(i)) % AVATAR_COLORS.length;
    }
    const initial = ([...folder][0] ?? "").toUpperCase();
    return ui.box({ w: 16, h: 16, radius: 4, center: true, fill: AVATAR_COLORS[color], border: "avatar-ring" }, [
        ui.text(initial, { size: 11, lineHeight: 14, color: "avatar-text", noWrap: true }),
    ]);
}

// The project's logo: the session's project id first, then the closest project directory above it.
// A known project with no logo (an empty entry) settles it: the directory above may be another
// project (a parent folder such as ~/Projects with its own logo), and that logo is not this
// session's, so the walk stops at the first known project root either way.
function projectSrc(env, e) {
    const server = e.session.serverId;
    const key = model.iconKey(server, e.session.projectId);
    if (key && key in env.projectIcons) {
        return env.projectIcons[key] || null;
    }
    let dir = e.session.directory;
    while (dir) {
        const dirId = model.dirKey(server, dir);
        if (dirId in env.projectIcons) {
            return env.projectIcons[dirId] || null;
        }
        const parent = dir.replace(/\/+$/, "").replace(/\/[^/]*$/, "");
        if (parent === dir || parent === "") {
            break;
        }
        dir = parent;
    }
    return null;
}

function projectMark(env, e) {
    const src = projectSrc(env, e);
    const letter = folderMark(model.folder(e.session.directory));
    return src ? ui.image({ ...PROJECT_ICON, src }, letter) : letter;
}

function card(v, env, e, active) {
    const s = e.session;
    const I18n = env.I18n;
    const title = s.title !== "" ? s.title : I18n.T("untitled");
    const blocked = waits(e);
    const words = [
        ui.text(title, TITLE, { maxW: env.narrow ? undefined : 360 }),
        ui.text(line(env, e), LINE),
    ];
    const wordBox = { grow: 1, shrink: true, minW: 0 };
    const kids = [
        ui.box(LIT),
        projectMark(env, e),
        env.narrow ? ui.col(wordBox, words) : ui.row(wordBox, { gap: 6, align: "center" }, words),
    ];
    if (e.status === "working") {
        const spinner = ui.icon("radar", { size: 12, color: "icon-weak" });
        kids.push(ui.row(AGE_DOT, [spinner, ui.text(elapsed(I18n, env.now - e.since), AGE)]));
    } else {
        const when = ui.text(age(I18n, env.now - e.since), AGE);
        if (blocked || e.unread) {
            const dot = ui.box({ w: 6, h: 6, radius: 3, fill: e.status === "failed" ? "status-danger" : "accent" });
            kids.push(ui.row(AGE_DOT, [dot, when]));
        } else {
            kids.push(when);
        }
    }

    const row = ui.frame(
        withStyle(CARD, {
            key: `row-${key(e)}`,
            h: env.narrow ? 44 : 32,
            fill: active ? "surface-hover" : undefined,
            label: rowLabel(env, e, title),
            press: "surface-press",
            onPress: v.Handler(() => {
                env.open(e);
            }),
            keys: blocked ? ["ArrowLeft"] : undefined,
            onKey: blocked
                ? v.Handler(() => {
                      env.enterCard(e);
                  })
                : undefined,
        }),
        kids
    );
    if (!blocked) {
        return ui.row({ w: "full" }, [row]);
    }
    return ui.row({ w: "full", gap: 4, align: "center" }, [
        row,
        ui.button({
            key: `reply-${key(e)}`,
            text: I18n.T("reply.open"),
            label: I18n.T("reply.label", { title }),
            size: env.narrow ? "large" : "small",
            h: env.narrow ? 44 : undefined,
            variant: "ghost",
            onPress: v.Handler(() => {
                env.enterCard(e);
            }),
        }),
    ]);
}

// An answer's mark (`question-option-check`): a circle for one answer, a square for several,
// accent with a dot or a tick once picked.
function mark(multi, on, busy) {
    if (busy) {
        return ui.box(MARK_SLOT, [ui.loader(now({ size: 12 }))]);
    }
    const radius = multi ? 4 : 8;
    if (on) {
        const inner = multi
            ? ui.icon("check", now({ size: 14, color: "icon-on-accent" }))
            : ui.box(now({ w: 6, h: 6, radius: 3, fill: "icon-on-accent" }));
        return ui.box(MARK_SLOT, [ui.box(now({ w: 16, h: 16, radius, center: true, fill: "accent" }), [inner])]);
    }
    return ui.box(MARK_SLOT, [ui.box(now({ w: 16, h: 16, radius, fill: "surface-1", border: "border-strong" }))]);
}

function questionBody(v, env, b, kids, foot) {
    const I18n = env.I18n;
    const draft = env.draft(b);
    const sending = env.sending;
    const busy = sending.kind === "sending" && sending.id === b.id;
    const tab = env.tab(b);
    const f = b.fields[tab - 1];
    if (f == null) {
        return;
    }
    const last = tab === b.fields.length;
    const multi = f.kind === "multi";
    const question = f.description !== "" ? f.description : f.title;

    // The heading: the question, and the progress when there are several.
    const actions = [];
    if (b.fields.length > 1) {
        const segments = [];
        for (let i = 1; i <= b.fields.length; i++) {
            const g = b.fields[i - 1];
            const done = env.answered(b, g);
            segments.push(
                ui.box(
                    SEGMENT,
                    {
                        key: `ans-seg-${i}`,
                        label: I18n.T(i === tab ? "answer.question.current" : "answer.question", { number: i, total: b.fields.length }),
                        onPress: v.Handler(() => {
                            env.setTab(b, i);
                        }),
                    },
                    [ui.box(now({ w: 14, h: 2, fill: i === tab ? "icon-weak" : done ? "accent" : "surface-4" }))]
                )
            );
        }
        actions.push(ui.row(SEGMENTS, segments));
    }
    const heading = [ui.text(question, HEADING)];
    if (actions.length > 0) {
        heading.push(ui.row(ACTIONS, actions));
    }
    kids.push(ui.row(HEADER, heading));

    // The answers.
    const options = [];
    for (const o of reply.options(f, I18n)) {
        const on = reply.picked(draft, f.key, o.value);
        const texts = [ui.text(o.label, LABEL)];
        if (o.description) {
            texts.push(ui.text(o.description, DESC));
        }
        options.push(
            ui.row(
                OPTION,
                {
                    key: `ans-${f.key}-${o.value}`,
                    // Assistive tech doesn't read a button's selected state, so the label says it.
                    label: on ? I18n.T("answer.picked", { label: o.label }) : o.label,
                    // Buttons (Rune moves a radio group's pick with its focus, and a pick here goes on to the
                    // next question), picked by their fill and label: a selected-capable row draws no focus ring.
                    role: "button",
                    disabled: busy,
                    align: o.description ? "start" : "center",
                    fill: on ? "surface-3" : undefined,
                    hoverGroup: true,
                    press: "surface-press",
                    onPress: v.Handler(() => {
                        env.pick(b, f, o.value);
                    }),
                },
                [ui.box(LIT), mark(multi, on, busy && sending.choice === `${f.key}=${o.value}`), ui.col(OPTION_TEXTS, texts)]
            )
        );
    }
    if (options.length > 0) {
        kids.push(ui.frame(OPTIONS, options));
    }

    // The bar: the typed answer and the next or send button. A single question answered with one
    // pick needs neither: the pick sends it.
    let field;
    if (reply.typable(f)) {
        field = env.answers[env.typedIndex(b, f) - 1];
    }
    // One answer to pick and no typing: the pick sends it (a lone question) or goes on.
    if (field == null && !multi && (reply.instant(b) || !last)) {
        return;
    }
    const bar = [];
    if (field) {
        bar.push(
            ui.row(
                now({
                    key: `ans-typed-row-${f.key}`,
                    grow: 1,
                    shrink: true,
                    minW: 0,
                    h: 28,
                    align: "center",
                }),
                [
                    ui.field(
                        now({
                            key: `ans-typed-${f.key}`,
                            // Escape: back to the row (the editor's `KeyPressed`).
                            keys: ["Escape"],
                            editor: field,
                            variant: "bare",
                            placeholder: I18n.T(f.kind === "number" ? "answer.number" : f.options.length > 0 ? "answer.custom" : "answer.text"),
                            label: question,
                            disabled: busy,
                            grow: 1,
                        })
                    ),
                ]
            )
        );
    }
    const ready = !last || env.answer(b) != null;
    const sendingNow = busy && sending.choice === "submit";
    // The composer's advance button (`composer_advance_button`): 28 pt, the submit look on the last
    // question and the neutral one before it, faded while there's nothing to send.
    const glyph = sendingNow
        ? ui.loader(now({ size: 14, pin: { top: 7, left: 7 } }))
        : ui.icon(last ? "arrow-up" : "arrow-right", now({ size: 16, color: last ? "bg-base" : "text-base", pin: { top: 6, left: 6 } }));
    bar.push(
        ui.box(ADVANCE, { opacity: ready || sendingNow ? undefined : last ? 0.4 : 0.5 }, [
            ui.button(
                now({
                    key: "ans-submit",
                    variant: last ? "submit" : "neutral",
                    label: I18n.T(last ? "answer.send" : "answer.next"),
                    help: I18n.T(last ? "answer.send" : "answer.next"),
                    w: 28,
                    h: 28,
                    disabled: busy,
                    onPress: v.Handler(() => {
                        if (ready && !busy) {
                            env.advance(b);
                        }
                    }),
                })
            ),
            glyph,
        ])
    );
    // A press anywhere on the bar but its button types into the field: its padding is part of it.
    foot.push(
        ui.row(
            BAR,
            {
                justify: field ? undefined : "end",
                onPress: field
                    ? v.Handler(() => {
                          env.focusAnswer(field);
                      })
                    : undefined,
                // Pressable, but no control of its own: not a Tab stop.
                role: "group",
                focusable: false,
            },
            bar
        )
    );
}

function permissionBody(v, env, b, kids, foot) {
    const I18n = env.I18n;
    const sending = env.sending;
    const busy = sending.kind === "sending" && sending.id === b.id;
    kids.push(ui.text(b.text !== "" ? b.text : I18n.T("waiting.permission"), REQUEST));
    if (b.input.length > 0) {
        const args = [];
        for (let i = 0; i < b.input.length && i < MAX_ARGS; i++) {
            args.push(ui.text(b.input[i], ARG));
        }
        kids.push(ui.box(ARGS_ROW, [ui.col(ARGS, args)]));
    }
    function answer(decision, label, variant) {
        return ui.button(
            now({
                key: `perm-${decision}`,
                text: I18n.T(label),
                variant,
                size: "small",
                disabled: busy,
                loading: busy && sending.choice === decision,
                onPress: v.Handler(() => {
                    env.decide(b, decision);
                }),
            })
        );
    }
    foot.push(
        ui.row(FOOTER, [
            answer("reject", "permission.deny", "ghost"),
            answer("always", "permission.always", "neutral"),
            answer("once", "permission.once", "primary"),
        ])
    );
}

function replyPage(v, env, e) {
    const I18n = env.I18n;
    const kids = [];
    const foot = [];
    const b = e.blocked;
    if (b && b.kind === "question") {
        questionBody(v, env, b, kids, foot);
    } else if (b && b.kind === "permission") {
        permissionBody(v, env, b, kids, foot);
    } else {
        // What it waits for isn't known here (another server's session): answer it in its tab.
        kids.push(ui.text(I18n.T(e.status === "approval" ? "waiting.permission" : "waiting.answer"), REQUEST));
        foot.push(
            ui.row(FOOTER, [
                ui.button(
                    now({
                        key: "ans-open",
                        text: I18n.T("answer.open"),
                        variant: "primary",
                        size: "small",
                        onPress: v.Handler(() => {
                            env.open(e);
                        }),
                    })
                ),
            ])
        );
    }
    const title = e.session.title !== "" ? e.session.title : I18n.T("untitled");
    const parts = [
        ui.row(SEARCH, { key: "inbox-reply-header", h: env.narrow ? 48 : 40 }, [
            ui.button({
                key: "inbox-reply-back",
                text: I18n.T("reply.back"),
                variant: "ghost",
                size: env.narrow ? "large" : "small",
                h: env.narrow ? 44 : undefined,
                onPress: v.Handler(() => {
                    env.leaveCard(e);
                }),
            }),
            ui.text(title, TITLE),
        ]),
        ui.divider({ color: "border-weak" }),
        ui.col(BODY, kids),
    ];
    if (foot.length > 0) {
        // The typed answer sits under a hairline as the Search row does; the permission's
        // answers sit under the request without one.
        if (b && b.kind === "question") {
            parts.push(ui.divider(now({})));
        }
        for (const node of foot) {
            parts.push(node);
        }
    }
    return ui.frame(
        withStyle(REPLY, {
            label: I18n.T("reply.label", { title }),
            onKey: v.Handler(() => {
                env.leaveCard(e);
            }),
        }),
        parts
    );
}

function render(v, env) {
    if (env.replying) {
        return replyPage(v, env, env.replying);
    }
    const I18n = env.I18n;
    const sec = env.sections;
    const rows = [];
    let highlightFirst = env.search.Focused();

    // limit is 0 for every row; Recent draws only its newest slice. count hides the
    // section's number where the drawn rows are fewer than the matches.
    function group(id, title, entries, limit, count) {
        const shown = entries.filter((e) => model.matches(e, env.query));
        if (shown.length === 0) {
            return;
        }
        const header = [ui.text(title, GROUP_TEXT)];
        if (count) {
            header.push(ui.text(String(shown.length), GROUP_TEXT));
        }
        rows.push(ui.row(GROUP, { key: `group-${id}` }, header));
        const drawn = limit ? Math.min(shown.length, limit) : shown.length;
        for (let i = 0; i < drawn; i++) {
            rows.push(card(v, env, shown[i], highlightFirst));
            highlightFirst = false;
        }
    }

    group("catchup", I18n.T("section.catchup"), sec.needs, 0, true);
    group("working", I18n.T("section.working"), sec.working, 0, true);
    group("recent", I18n.T("section.recent"), sec.recent, model.RECENT_LIMIT, false);
    if (rows.length === 0) {
        rows.push(ui.box(EMPTY, [ui.text(I18n.T(env.query !== "" ? "search.empty" : "empty"), EMPTY_TEXT)]));
    }

    const search = ui.row(SEARCH, { h: env.narrow ? 44 : 40 }, [
        ui.icon("magnifying-glass", { size: 16, color: "icon-weak" }),
        ui.field({
            key: "inbox-search-field",
            editor: env.search,
            // ↓ and ↑ to the first and last row (the editor's `KeyPressed`).
            keys: ["ArrowDown", "ArrowUp"],
            placeholder: I18n.T("search"),
            variant: "bare",
            label: I18n.T("search"),
            grow: 1,
            shrink: true,
            minW: 0,
        }),
    ]);
    return ui.col({ key: "inbox-pill-root", w: "full", h: "full" }, [
        search,
        ui.divider({ color: "border-weak" }),
        ui.frame(LIST, rows),
    ]);
}

// The Settings page body: one row for the header button's visibility, bound by init.js to the
// buttonHidden store, the same store the palette command toggles.
function settings(v, env) {
    return ui.col({ w: "full", gap: 16 }, [
        ui.settingsList({ title: env.I18n.T("settings.section") }, [
            ui.settingsRow(
                { id: "inbox-hide-button", title: env.I18n.T("settings.hideButton"), description: env.I18n.T("settings.hideButton.description") },
                ui.switch({
                    checked: env.hidden === true,
                    label: env.I18n.T("settings.hideButton"),
                    onChange: (event) => env.setHidden(event.checked === true),
                })
            ),
        ]),
    ]);
}

module.exports = { key, render, settings };
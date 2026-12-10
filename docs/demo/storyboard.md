# MeetAlert demo — storyboard (13.1 s, loops)

Real code: `AlertContent` + `Theme` from `Sources/MeetAlert/AlertPanel.swift` / `AlertStyles.swift` / `Theme.swift` (+ `PopupBlock.swift`, which `AlertPanel.swift` needs), compiled unchanged
(`stubs.swift` stands in for `Store.Meeting`, `Store.AlertStyle`/`AlertState` and `Ntfy.provider`). The alert uses the default style
before a meeting, Island. Status-item text/symbol follow `Store.menuBarTextFor/symbolFor`; menu rows copy `MenuContent`
in `MeetAlertApp.swift`. Fake data: "Design review" 9:46–10:15 AM (Zoom), Customer sync, Team lunch, Roadmap planning; calendar "Work".

| # | Scene | Start | Dur | What happens | Caption |
|---|-------|-------|-----|--------------|---------|
| 1 | menu bar | 0.0 | 2.4 | Menu bar only, clock 9:41. Status item: clock glyph + "in 5m · Design review". | Your next meeting sits in the menu bar |
| 2 | menu | 2.4 | 4.2 | Cursor glides to the status item, click: item highlights, menu opens at once (Next Up: 4 meetings, Ignore, Settings…, About, Quit). Hover highlights the enabled rows under the cursor (the in-person "Team lunch" row is disabled gray, as in a real menu). Click on the desktop: menu closes at once, cursor fades. | Open the menu for today's meetings |
| 3 | alert | 6.6 | 3.0 | Clock 9:43, status item "in 3m", glyph turns to the alert badge. The collapsed Island slides in under the menu bar (real 0.28 s ease-out, 14 pt) and stays: "Starting in  Design review  3 min". | A small Island waits at the top of the screen |
| 4 | join | 9.6 | 3.5 | Cursor glides to the Island, which opens (Join / Snooze 5 Min / Dismiss / Ignore Series / More); cursor moves to Join, click pulse, panel fades out (real 0.15 s), cursor fades. | Point at it to open it, then Join the call |

Transitions: 0.2 s crossfade between scenes; captions fade old 0–0.12 s / new 0.12–0.35 s (never two pills at once); the last 0.2 s
dissolves into scene 1's first frame (clean loop).
Cursor: system arrow (`NSCursor.arrow`), eased 0.5–0.75 s glides on a slight arc, click = dip + white ripple; visible only while it points at something.
Render: `./render.sh` (swiftc + 30 fps frames + encode). Panel countdown reads "3 min" because `DemoClock.now` is pinned to 9:43:02.

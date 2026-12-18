# Hearthbeat

A health app for your World of Warcraft Forever character. It counts the
steps you take, the hours you sleep, and what you eat — and shows them as
three rings you can close every day.

## Install

The repo folder is linked straight into the game by the installer one level
up:

```bash
../install.sh
```

Then restart the game (a `/reload` is not enough the first time) and tick
Hearthbeat in the AddOns list on the character screen. After that, edits to
these files are live on `/reload`.

## Use

- The badge at the top of the screen shows today's steps, sleep and meals,
  each with a progress bar. Drag it to move it.
- Click the badge (or `/hb`, or the add-on list in the minimap menu) to open
  the dashboard. It opens on **Summary**: one ring per metric, a week of
  closed rings, and today's totals.
- Each metric has its own page with a hero number, four stats and a 7 / 30 /
  90 day chart. Hover any bar for that day's detail.
- Right-click the badge for settings: daily goals, units, alerts, badge size,
  window size.
- When a goal is reached, a card slides in at the top of the screen. Close all
  three in one day and you get a fourth.
- **Friends** compares your rings with whoever in your guild or group has
  shared theirs, and `/hb share guild` posts today's rings to chat as a line
  anyone can read.

### Commands

| Command | What it does |
| --- | --- |
| `/hb` | open or close the dashboard |
| `/hb today` | today's steps in chat |
| `/hb sleep` | today's sleep, and whether you are somewhere restful |
| `/hb food` | what you have eaten today, by food group |
| `/hb goal 8000` | set the daily step goal |
| `/hb auras` | list your buffs with spell ids — use this in a sleeping bag |
| `/hb bedspell <id>` | tell Hearthbeat a spell id means "in bed" |
| `/hb share guild` | post today's rings to guild chat (also `party`, `raid`, `say`, or a name) |
| `/hb share` | show the line you would send, without sending it |
| `/hb share off` / `on` | stop or resume sharing, including answering others |
| `/hb friends` | compare rings with your guild and group |
| `/hb badge` / `/hb lock` / `/hb reset` | show, lock or reposition the badge |

## The three metrics

### Steps

Ten times a second it reads how fast your character is moving. Distance on
foot becomes steps, using a walking stride of 1.25 yards and a running stride
of 2.4 yards, so a normal run is about 3 steps a second and an hour of running
is roughly 10,500 steps. The default goal is 10,000.

Counted: walking, running, backpedalling, cat and bear form.
Not counted: mounts, flying, flight paths, vehicles, travel form, ghost wolf,
aquatic and flight form, swimming, being dead or a ghost.

Forever's client can hide your exact speed in some combat situations. When
that happens Hearthbeat falls back to "are you moving?" times your last known
on-foot speed, so steps keep counting.

### Sleep

Two things count, and both add to the same daily number:

- **Offline sleep.** When you log out somewhere restful — an inn, a city, or a
  Cozy Sleeping Bag — Hearthbeat notes the time. When you log back in it
  measures the gap. Default goal is 8 hours.
- **Naps.** Time spent lying in a sleeping bag while actually playing. Only
  that: the bag is told apart from an ordinary inn or city by the name of the
  buff it applies, matched narrowly on purpose, because a broader match once
  read the plain inn/city rested buff and an unrelated campfire buff as the
  same thing and counted standing around as a nap.

A night is filed under the day you *woke up*, the way a phone health app files
last night's sleep under this morning. Under 10 minutes is treated as a relog,
and over 16 hours as being away rather than asleep — `/hb sleep` will tell you
when a session was not counted and why.

Two details make this work. The game fires no "you went to bed" event, so the
logout note is written during `PLAYER_LOGOUT`, which is the last moment before
saved variables are flushed — the same hook Blizzard's own code uses to save
window positions. And nothing is *queried* at that point: whether you are
resting is tracked continuously and the logout handler only writes numbers it
already has, because by then the world is partly torn down.

Durations are timed on the server clock where the client offers one, so a
machine whose clock drifts overnight cannot invent or erase hours. Which
calendar day you woke up on still uses local time.

### Food

Knowing *that* you ate is easy — the game applies an eating aura. Knowing
*what* you ate is the hard part, because the aura is just called "Food" and
there is no way to look an item up from a spell. So Hearthbeat watches the
item being used and waits for the game to confirm it:

1. A hook on every route an item can be used by — bags, action bars,
   keybinds, `/use` macros, equipped items — records what you just clicked,
   if it is Food & Drink.
2. That candidate is committed only when the game confirms, either by a
   successful Food or Drink cast or by the eating aura appearing.
3. If no confirmation arrives, it is dropped.

Step 3 is the point: clicking food while moving, in combat or already full
does nothing, and counting those would turn every interrupted snack into a
meal. The default goal is 3 meals a day.

Drinks are tracked separately from meals, so twenty waters between pulls do
not close your meal ring. Everything you eat is also sorted into food groups —
meat, fish, bread, fruit and veg, cheese and egg, pie and sweets, soup, booze,
drink — to give the diet breakdown on the Food page. There is no judgement
about whether pie is worse than fish: the game has no opinion, and neither
does this.

Food groups come from the item's name rather than an item database, because
Azeroth names its food plainly and that keeps working when the server adds
something new. The matching is careful about whole words — otherwise whale
meat would be filed under booze, and a watermelon would be a drink.

## Sharing your rings

You can link today's rings in chat the way you link a profession, and compare
them with your guild and group on the **Friends** page.

What gets sent is an ordinary chat line, not a hyperlink:

```
[Hearthbeat] today: Steps 12,431/10,000 · Sleep 7h52m/8h · Food 3/3 - 2 of 3 rings closed, 4 day streak
```

A player without the add-on reads exactly that, which is the point — it makes
sense on its own, and it says where it came from. A player *with* the add-on
never sees the raw line: a chat filter recognises it and swaps in a clickable
link that opens a profile card with their rings drawn properly. Clicking also
asks that player's client for the fuller version over an addon message, so the
card fills in without anything extra travelling through chat.

### What is and is not trustworthy

**Every number another player sends you is a claim, and Hearthbeat says so
wherever it shows one.**

The add-on runs on each player's own machine. Anyone can edit their
SavedVariables or the Lua and report whatever they like. No signature,
checksum or obfuscation changes that, because the client that would sign is
the client that lies — so Hearthbeat does not pretend otherwise, and there is
deliberately **no checksum on the payload**, because one would only look like
security. (The code says so too, so nobody later "improves" it into a fake
authentication scheme.) A hand-typed chat line is indistinguishable from one
the add-on wrote, and that is simply true of any add-on that reports its own
numbers.

So facts are sorted into three kinds, and a lower kind is never dressed up as
a higher one:

| | What it is | Forgeable? |
| --- | --- | --- |
| **Envelope** | who sent it — the sender on the chat or addon-message event | No. You can be someone else, but you cannot *claim* to be someone else |
| **Claim** | the numbers: steps, sleep, meals, goals, rings, streak | **Yes, completely** |
| **Check** | the plausibility verdict, worked out by the *receiver* | No — your client computes it from the claim |

Two rules follow, and both are enforced in code rather than by convention:

- **Identity comes from the envelope, never the payload.** There is no name
  field on the wire at all, so there is nothing to spoof. A card shows who
  the chat event said it came from.
- **Your own echo is never a rival.** Addon messages sent to guild or party
  come back to the sender, so the add-on recognises itself and drops them.
  It does *not* try to learn its own full name by matching the content of
  something it sent: a chat line is public, so anyone could paste yours back
  and have your client file *them* as you — which would make an attacker
  invisible rather than merely a namesake. Replies are matched by content
  (they carry your own numbers, so an echo is unmistakable); chat lines are
  not matched at all.
- **Nothing received is ever written to the save file.** Shared profiles live
  in memory and are forgotten at logout. That is the strongest available
  answer to "a hostile payload must not grow the save file": it cannot,
  because nothing is kept. The cost is that an offline friend's last rings
  are not remembered, which is a fair trade.

### The plausibility envelope

Your client checks whether an arriving claim is *possible*, which is cheap and
decidable, rather than whether it is *honest*, which is neither. Three
verdicts:

- **ok** — inside what a day of play allows. Nothing is shown.
- **unusually high** — possible, but implausible for one day. Amber marker.
- **more than the game allows** — impossible. Red marker, with the failed
  check named in the tooltip. Still shown, never silently trusted and never
  silently dropped.

The checks are arithmetic, not opinion:

- **Steps against time on foot.** Hearthbeat already records how long you
  spent moving, and sends it, so a receiver can work out the ceiling: at
  15 yd/s over a 1.25 yd stride, 12 steps a second is the most the sensor can
  log. 50,000 steps on ten minutes of movement is impossible, full stop. This
  is the strongest check there is, because both numbers are in the same claim.
- **A day holds 24 hours.** Sleep plus time on foot cannot exceed it.
- **Ceilings per metric** — steps, sleep and meals each have a hard maximum
  and a "this wants flagging" threshold.
- **Streaks cannot predate the add-on**, and rings closed cannot exceed rings.

What is **deliberately not checked** is whether someone set an easy goal. A
one-step goal is a choice about your own day, not a forged measurement, and
flagging it would call a gentle player a liar — exactly the failure the
envelope exists to avoid. The card shows the goal next to the value, so you
can see a 10-step goal for what it is. Showing the number beats grading it.

**None of this detects lying.** Someone who claims 9,800 steps when they
walked 4,200 passes every check, and that is the design working as intended.
This is for friends and guildmates who want to play honestly, which is why
there is no global leaderboard: a ranking of self-reported numbers would
present forgeable figures as authoritative, and the only people it would
reward are the ones who edited a text file.

### Being a good citizen on the wire

- **Nothing is ever broadcast automatically.** The add-on replies to a
  request, or sends what you explicitly shared.
- **A request is only answered** if the asker is in your guild, your group, on
  your friends list, or someone you shared with in the last ten minutes. A
  stranger gets no reply at all — not even a refusal, since a reply is exactly
  the reflection that rule exists to prevent.
- **Only today is ever answered.** Letting someone pull an arbitrary date out
  of another player's history is a question nobody asked for.
- **Outgoing messages use a token bucket** with the same numbers the client's
  own queue uses — a burst of ten, then one a second — because every add-on
  spends from the same budget.
- **One claim is one message.** There is no chunking and no reassembly buffer,
  which removes that whole class of attack; a day of rings fits comfortably.
- **Inbound is rate limited per sender**, and every table that holds anything
  from the wire has a hard cap.

## How it looks

The add-on borrows the client's own art so it sits in the game rather than
on top of it:

- The window and the badge use **GenericMetal**, the nine-slice border kit
  Camelot ships its own corner art for, over a tiled
  `UI-Background-Marble` stone background darkened enough to read numbers against.
- The window has a title bar built from the game's own tiled title atlas
  (`_UI-Frame-TitleTile`), the name centred on it in title gold, and the
  real `UIPanelCloseButton` rather than a hand-drawn X. It sits clear of
  the top edge and both corners rather than flush against them: the
  ornamental corner piece on GenericMetal reaches in further than the
  straight edge, so anything inset only as far as the plain border sits
  under the flourish instead of past it. The sidebar carries no separate
  panel of its own for the same reason - a second rectangle with its own
  edge, inset less than the border art needs, always risked painting over
  it somewhere; the window's shared stone background covers that area
  without ever being able to overlap the frame again.
- Content panels use **InsetFrameTemplate**, the sunken inset the game uses
  for its own content areas. Every panel goes through `W.Card`, so that is
  one line.
- Headings are the game's title gold; the per-metric accents stay on the
  data itself - rings, bars and the sidebar marker - so each metric is
  still identifiable at a glance.

Not parchment: parchment suits a dialogue scroll, not a stats panel.

`NineSliceUtil` and `NineSliceLayouts` are globals on this client, and
`ApplyLayout` builds the border pieces on any plain frame. Every call is
guarded, so a client missing the kit falls back to a flat border instead of
losing its frame. The tests assert the themed path actually ran - a silent
fallback would pass a smoke test and look wrong in game.

The rings are a single **Cooldown swipe**, fed the add-on's own donut
texture (`Textures/ring.tga`) as the swipe art and frozen with `Pause()` at
a fixed fraction rather than left to count down. The first version stepped
soft round dots around the circle instead; overlapping translucent sprites
composite their anti-aliased edges into each other, so the join rippled
visibly along both edges of the band no matter how many dots were used or
how soft they were - a single hardware-drawn shape was the actual fix, not
a smoother sprite. A frame missing the Cooldown swipe API falls back to the
sprite ring rather than drawing nothing.

Settings is the one page whose content is open-ended - one row per tracked
metric, and metrics only get added over time - so it lives in a small
scroll panel (`W.ScrollPanel` in `UI/Widgets.lua`) instead of a plain
frame: content that would not have fit the window clips instead of
spilling past its bottom edge into the game world behind it, and the mouse
wheel reaches the rest. It clips and pans by hand rather than using the
Blizzard scroll frame templates, because those tie the scroll child's
width to the viewport's and need re-syncing on every resize; a settings
list is one column wide with wrapping turned off, so its height never
depends on that width in the first place, and clipping plus a wheel
handler does the same job without the upkeep.

## Checking it still works

```bash
Tools/check.sh
```

That syntax-checks every file, confirms the `.toc` and the files on disk agree,
and runs the tests — 748 of them. The interesting one is
`Tests/integration.lua`, which mocks enough of the WoW client to load the whole
add-on, boot it, walk, eat, sleep, build every page and run every slash
command. It catches the runtime mistakes a syntax check cannot.
`Tests/share_integration.lua` does the same for sharing: two clients cannot be
run in one Lua state, so the far end is simulated the only faithful way there
is — by feeding this client exactly the bytes a second client would have sent,
produced by the same codec.

```bash
lua5.1 Tests/integration.lua        # the whole add-on, headless
lua5.1 Tests/food_types.lua         # food classification
lua5.1 Tests/sleep_math.lua         # what counts as a night's sleep
lua5.1 Tests/share_codec.lua        # what a shared profile looks like on the wire
lua5.1 Tests/share_plausible.lua    # which claims are possible
lua5.1 Tests/share_hostile.lua      # malformed, injected and fuzzed payloads
lua5.1 Tests/share_integration.lua  # sharing end to end against a mock client
```

`Tests/share_hostile.lua` is the one worth knowing about. Everything arriving
over chat or an addon message was written by another player's machine, so it
is treated as attacker-controlled throughout: the decoders are fuzzed with
injected escape sequences, oversized and malformed payloads and thousands of
mutated ones, and three invariants are asserted every time — the call returns
rather than throwing, what comes back is either nil or a bounded set of known
metrics with finite non-negative numbers, and no string that survives can
draw a hyperlink, a texture or a colour in the profile card. A metric id of
`|Hitem:6948|h[Hearthstone]|h` would otherwise put a working item link inside
our own UI, which is one `gsub` away if a wire string ever reaches a
`FontString` unexamined.

## Still to confirm in game

The sleep and food sensors were built against this client's own API
definitions, but three things can only be settled by playing:

- **The sleeping bag's buff.** Forever's Cozy Sleeping Bag is reported to
  apply "Well-Rested", spell `429959`, but that comes from a single fan guide.
  Naps (time lying in the bag while still playing) are counted from this
  buff specifically, matched narrowly on purpose: a broader match used to
  also catch the ordinary inn/city rested buff and an unrelated campfire
  buff, so standing around read as napping. The narrower match means that
  if the real buff turns out to be named something else entirely, naps
  will not be counted until corrected. Run `/hb auras` while lying in one;
  if the buff is listed but not marked, run `/hb bedspell <id>` and it will
  be from then on.
- **Which Food spell id your food uses.** Vanilla has about forty, one per
  food tier, and all of them are listed. If something you eat is not logged,
  `/hb food` showing nothing after a confirmed meal is the symptom.
- **Sleep needs a full logout and login to register**, so testing it means
  logging out in an inn and coming back, not a `/reload`.

Sharing adds a handful more, and they need **two clients talking to each
other**, which is the one thing the tests cannot stand in for. In rough order
of how much rides on them:

1. **Are addon messages allowed on this realm at all?** This is the big one.
   `C_ChatInfo.AreOutgoingAddonChatMessagesRestricted` is documented as being
   controlled realm by realm, and `SendAddonMessageResult` has an
   `AddOnMessageLockdown` value, so the possibility is real and cannot be
   settled from the client's source. Hearthbeat checks at login and degrades
   to "the chat line still works" if the answer is no. Run `/hb share on` then
   `/hb friends` with `/hb` debug on and watch for `addon messages are locked
   down`. If they are off, the Friends page cannot fill and the profile card
   stays "summary only" — but linking still works, which is the half that
   matters most.
2. **Does the chat line survive being sent?** `/hb share guild` and read it
   back on another character. It should arrive word for word.
3. **Does the filter turn it into a link, and does the link open the card?**
   Two clients, both with the add-on. The sender sees their own line
   decorated too (`CHAT_MSG_WHISPER_INFORM` and the guild echo), so some of
   this is checkable from one side.
4. **Does `|Haddon:hearthbeat:1|h` actually render and click through?** The
   `addon` link type was chosen precisely because it is pre-registered by the
   client, so the renderer is guaranteed to accept it where an invented prefix
   might not — but whether the link draws is decided C-side and no amount of
   reading the Lua settles it.
5. **Does a request get answered?** Have the other character click your link;
   their client should whisper a request and yours should answer. `/hb` debug
   prints both sides.
6. **Inside a dungeon or raid, the line stays plain text.** Chat filters are
   skipped when the client marks chat arguments secret, which it does under
   instance restrictions — so expect no link there. Addon messages are *not*
   affected, so the Friends page should keep working. Worth confirming both
   halves of that.
7. **Guild detection.** `GetGuildRosterInfo` does not exist on this client, so
   the roster is read through `C_Club.GetGuildClubId` → `GetClubMembers` →
   `GetMemberInfo`. If a guildmate's request goes unanswered with
   `stranger` in the debug output, that chain is the thing to look at — and
   note it goes secret inside instances.
8. **Your own character must appear once.** A live client showed
   "Bybsie (you)" and "Bybsie Kox" as two rows, both the same character:
   `UnitName("player")` gives the bare name, the wire gives `Bybsie-Kox`, and
   every realm getter on this client returns empty, so the two could not be
   matched up — and because addon messages to guild and party echo back to the
   sender, the client was answering its own broadcast. Fixed, but worth a
   second look in game: share to guild, press Refresh, and confirm there is
   exactly one row with **(you)** on it.

   The fix has a deliberate, documented cost. Names are *not* split at the
   dash, because the second component is a surname here rather than a realm,
   and two characters really can share a first name. Since this client will
   not tell us our own suffix, anyone sharing *your* first name is folded
   into your own row and does not appear separately on the Friends page.
   Their messages are still received and still answered — nothing is
   silenced, and a client that does report a realm gets exact matching with
   no compromise at all. If a guildmate who shares your first name is missing
   from the list, that is this trade-off and not a new bug.

## Files

- `Core/` — events, module registry, saved data, day keys, history maths, goals
- `UI/` — theme tokens, widgets, bar chart, rings, badge, dashboard, toast, settings
- `Modules/Steps/` — the step sensor, its badge tile and page
- `Modules/Sleep/` — sleep maths, the logout/login sensor, its tile and page
- `Modules/Food/` — food classification, the consumption sensor, its tile and page
- `Modules/Summary/` — the rings front page
- `Modules/Share/` — the chat link, the plausibility envelope, the transport,
  and the Friends comparison page
- `Tests/`, `Tools/` — the mock client, the tests, the check script

## Adding a metric

The shell does the work. A module registers itself and declares a `metric`,
and the rings, goal alerts, settings stepper, streaks, history and chart all
follow:

```lua
HB:RegisterModule("water", {
    title = "Water", icon = "...", order = 40,
    metric = "water", unit = "cups",
    defaultGoal = 8, goalStep = 1, goalMin = 1, goalMax = 30,
    Format = function(v) return v .. " cups" end,
})
```

Write the number into `day.water` and call `HB:CheckGoals()`. Supply
`CreatePage` and `CreateBadgeTile` for a page and a tile of its own. Nothing
else needs to change — the Summary page reads `HB:Metrics()`, so a new ring
appears on its own, and it is shareable and comparable with no extra work.

Sharing adds one optional field: `wireKind`, which is `"count"` unless the
number is a duration, in which case it is `"seconds"` and the chat line writes
it as `7h52m` rather than `28320`. A plausibility ceiling is worth adding too,
in `Share.Plausible.BOUNDS` — without one a new metric gets a generous default
and is never flagged.

Ideas not built yet: Well Fed uptime, swim distance (already being recorded
silently), combat minutes as exercise, and weekly reports comparing alts.

The add-on name is the save-file key, so renaming it starts your history over.

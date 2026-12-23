# IQN — Intelligent Quest Navigator

**Private release candidate v0.5.0-beta-rc1 — not certified for public release.**

Quest Smarter. Explore Your Way.

IQN provides configurable directional quest navigation between questing hubs using Questie and TomTom.


Requires Questie and TomTom. Target: WoW Forever 1.60.1, interface 16001.
Preview 2 gameplay evidence: build 71619, Questie 12.22.0, TomTom 4.5.0-release.
This candidate requires targeted gameplay validation; other clients are not certified.

Close WoW, back up the IQN addon folder and account/per-character IQN SavedVariables, then replace Interface/AddOns/IQN with the IQN folder in this archive. Retain SavedVariables for upgrade testing. Schema 2 and compatible preferences are retained. Use /iqn start, /iqn stop, /iqn why, /iqn config, /iqn tutorial or /iqn submit.

Navigation: newly completed quests observed during a session receive turn-in preference in Auto or when aligned with the selected direction, after lock, skip and zone rules. Multiple newly completed quests use normal tie-breaks. Already complete quests at first scan retain normal ranking. Next Quest skips a quest until cycling resets or direction/zone changes. Cross-map direction and travel distance are not calculated. Incomplete live objective text can temporarily prevent matching; IQN does not guess missing item names. External waypoint recovery depends on TomTom support.

Feedback is local and opt-in; existing explicit consent is retained. /iqn feedback on or off; /iqn rate good or bad; /iqn note TEXT. Up to 2000 events are stored. /iqn feedback clear confirm clears event history. Manual reporting works with logging off: /iqn submit, enter description, optionally include diagnostics, generate, review and copy. Pending reports are stored per character. No automatic transmission. Avoid personal information and do not submit entire SavedVariables by default. Send reviewed reports to privateevil01@gmail.com or https://discord.gg/tt62vMgSmm.

Copyright (c) 2026 MysticModifier. All rights reserved. See LICENSE.txt. Public distribution awaits rights and release certification.

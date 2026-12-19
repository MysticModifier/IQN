# Testing and feedback

Use normal gameplay with feedback enabled. Record client, addon version, Questie/TomTom versions, quest IDs, expected/actual behavior and reproduction steps when possible.

Regression checklist (v0.4.1 pending):
- [ ] NPC turn-in and exploration navigation.
- [ ] Coldridge Valley quests 170, 183 and 182 resolve to suitable targets.
- [ ] Objective completion and turn-in redirect without manual scan.
- [ ] All compass directions, Auto, Forward, skip and lock.
- [ ] Feedback toggle persists across reload; OFF stops collection.
- [ ] `/iqn why` identifies unresolved quests; delayed rescan does not disrupt normal navigation.
- [ ] Ratings and notes appear in saved feedback.

Log out normally or `/reload` to flush `WTF/Account/<Account>/SavedVariables/IQN.lua`. This file contains IQNSettings and IQNFeedback. Submit privately to the IQN project, not GitHub. Review notes and data for private information before sharing. Logs use a pseudonymous tester ID and retain 2,000 events by default. Timing is session-local; distances are estimates. No automatic transmission occurs.

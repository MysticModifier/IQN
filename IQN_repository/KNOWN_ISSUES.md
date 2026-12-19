# Known issues

| ID | Finding | Status |
|---|---|---|
| IQN-001 | Arrow disappeared after turn-in to Grenn Whitebeard in Coldridge Valley; no next target | Open; delayed rescan in v0.4.1 pending validation |
| IQN-002 | Three unresolved quests: 170 A New Threat, 183 The Boar Hunter, 182 The Troll Cave | Open; experimental lookup pending validation |
| IQN-003 | Feedback disabled in v0.4, so earlier incident was not logged | Configuration issue; toggle and new-install default added |

Creature/object matching assumes Questie data structure and objective text compatibility. Exact cause not confirmed. Distances are map-coordinate estimates, not walking distances or yards. Cross-zone routing and other quest types are not fully qualified. No terrain-aware routing, reward scoring or adaptive learning yet.

When navigation stops, use `/iqn why`, then `/iqn scan`; record the output and whether the arrow returns. Do not clear feedback before exporting it.

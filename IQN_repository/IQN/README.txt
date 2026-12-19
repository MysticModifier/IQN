IQN v0.4 Alpha - Feedback testing release
Replace the IQN addon folder (back up the old folder first). /reload.
Existing navigation controls and scoring are retained. Hub selection is deferred.
Feedback is OFF by default. Each tester can opt in with /iqn feedback on.
/iqn feedback       Show status and commands
/iqn feedback off   Stop collection
/iqn rate good      Rate current recommendation
/iqn rate bad       Rate current recommendation
/iqn note TEXT      Record a note (up to 500 bytes; avoid private information)
/iqn feedback clear confirm   Clear collected entries
Log out normally or /reload to flush SavedVariables to disk.
Upload WTF/Account/<Account>/SavedVariables/IQN.lua for analysis.
This file also contains IQNSettings. No external transmission occurs.
Log holds latest 2000 events, with a local pseudonymous tester ID.
Elapsed times are session-local observations, not total quest duration.
Quest removal is not proof of turn-in; explicit turn-in events are logged separately.
Distances are map-coordinate estimates, not yards or actual walking distance.
No character names or account identifiers are intentionally collected; notes are verbatim.

0.4.1 Alpha: feedback toggle in panel; new installations default ON, existing preference retained. /iqn why lists unresolved quest IDs and live objective text. Experimental raw Questie creature/object lookup matches NPC/object name to live objective text. Delayed rescan after turn-in. Minimap button deferred. Live compatibility not verified.

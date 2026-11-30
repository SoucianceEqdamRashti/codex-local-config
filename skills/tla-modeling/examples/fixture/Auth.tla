---- MODULE Auth ----
VARIABLES key, effects
Keys == {"valid", "revoked", "unknown"}
Init == /\ key = "unknown" /\ effects = 0
Select(k) == /\ effects = 0 /\ key' = k /\ UNCHANGED effects
Call == /\ key = "valid"
        /\ effects = 0
        /\ effects' = 1
        /\ UNCHANGED key
Idle == UNCHANGED <<key, effects>>
Next == (\E k \in Keys : Select(k)) \/ Call \/ Idle
AuthorizedEffect == effects = 0 \/ key = "valid"
====

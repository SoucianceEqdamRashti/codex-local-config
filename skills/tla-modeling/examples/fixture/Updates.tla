---- MODULE Updates ----
EXTENDS Integers
VARIABLES version, saved, seen, committed
Clients == {"a", "b"}
Init == /\ version = 0 /\ saved = 0 /\ committed = {}
        /\ seen = [c \in Clients |-> -1]
Read(c) == /\ seen[c] = -1
           /\ seen' = [seen EXCEPT ![c] = version]
           /\ UNCHANGED <<version, saved, committed>>
Commit(c) == /\ c \notin committed /\ seen[c] >= 0
             /\ seen[c] = version
             /\ version' = version + 1
             /\ saved' = seen[c] + 1
             /\ committed' = committed \cup {c}
             /\ UNCHANGED seen
Idle == UNCHANGED <<version, saved, seen, committed>>
Next == (\E c \in Clients : Read(c) \/ Commit(c)) \/ Idle
NoLostUpdate == saved = version
====

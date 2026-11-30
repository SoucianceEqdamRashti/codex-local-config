---- MODULE Outbox ----
VARIABLES stored, row, sent
vars == <<stored, row, sent>>
Init == /\ stored = FALSE /\ row = FALSE /\ sent = FALSE
Commit == /\ ~stored /\ stored' = TRUE /\ row' = TRUE /\ UNCHANGED sent
Publish == /\ row /\ ~sent /\ sent' = TRUE /\ UNCHANGED <<stored, row>>
Idle == UNCHANGED vars
Next == Commit \/ Publish \/ Idle
Spec == Init /\ [][Next]_vars /\ WF_vars(Publish)
AtomicCommit == stored = row
EventualPublish == stored ~> sent
====

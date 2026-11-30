---- MODULE Delivery ----
EXTENDS Naturals
VARIABLES arrivals, remembered, effects
vars == <<arrivals, remembered, effects>>
Init == /\ arrivals = 0 /\ remembered = FALSE /\ effects = 0
Deliver == /\ arrivals < 2
           /\ arrivals' = arrivals + 1
           /\ remembered' = TRUE
           /\ effects' = IF remembered THEN effects ELSE effects + 1
Idle == UNCHANGED vars
Next == Deliver \/ Idle
AtMostOnce == effects <= 1
====

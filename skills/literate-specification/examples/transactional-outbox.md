# Transactional outbox — illustrative native TLA+ model

## Purpose, scope and boundaries

Model one order, one event intent, and a relay/broker boundary. The requirements fixture is illustrative.

## Requirement and property intent traceability

`OUTBOX-ATOMIC` → `OUTBOX-ATOMIC-P1`; `OUTBOX-ROLLBACK` → `OUTBOX-ROLLBACK-P1`; `OUTBOX-DELIVERY` → `OUTBOX-DELIVERY-P1`; `OUTBOX-RETRY-IDENTITY` → `OUTBOX-RETRY-IDENTITY-P1`.

## Actors and state ownership

The order transaction owns the durable order and intent. The relay may publish their event ID. The broker owns the recorded deliveries.

## State and initialization

The order and intent start absent, `stage` is open, and `deliveries` is empty.

## Actions, guards and transitions

`Commit` and `Rollback` compete from open. `Publish` is enabled after commit and before the retry bound. `Idle` permits stuttering.

## Atomicity boundaries

`Commit` makes order and intent durable simultaneously. Publishing is a separate step.

## Safety invariants

`Atomic` compares order and intent visibility and checks that a successful commit made both durable. `NoRollbackEffects` asserts absence after rollback. `StableEventIds` compares IDs observed in broker deliveries against the original illustrative event ID.

## Liveness properties

`EventuallyDelivered` requires a committed order to reach a broker delivery along fair behaviors.

## Fairness assumptions

We model the stated progress assumptions using weak fairness of `Publish` while continuously enabled. The broker is treated as available in this bounded model.

## Failure and recovery

Rollback is a pre-commit failure. A second publish represents an uncertain acknowledgement and retry. There is no exactly-once claim.

## Concurrency scenarios

Transaction outcome comes before publication; idle may interleave with enabled work. Multiple orders and competing relays are excluded.

## Abstractions and bounds

One order and one event ID, up to two publishes. A second delivery models at most one retry. The bound is an analysis choice.

## Implementation observables

Compare visibility through an independent connection and compare broker delivery IDs under controlled restart or retry.

## Known limitations

Illustrative only. The model omits explicit crash and broker-offline states, consumer deduplication, and queue scheduling.

## Executable formal source

```tla Outbox.tla =
---- MODULE Outbox ----
EXTENDS Naturals, Sequences
VARIABLES order, intent, stage, deliveries
vars == <<order, intent, stage, deliveries>>
Init == /\ order = FALSE /\ intent = FALSE
        /\ stage = "open" /\ deliveries = <<>>
Commit == /\ stage = "open"
          /\ order' = TRUE /\ intent' = TRUE /\ stage' = "committed"
          /\ UNCHANGED deliveries
Rollback == /\ stage = "open" /\ stage' = "rolledBack"
            /\ UNCHANGED <<order, intent, deliveries>>
Publish == /\ stage = "committed" /\ Len(deliveries) < 2
           /\ deliveries' = Append(deliveries, "event-1")
           /\ UNCHANGED <<order, intent, stage>>
Idle == UNCHANGED vars
Next == Commit \/ Rollback \/ Publish \/ Idle
Spec == Init /\ [][Next]_vars /\ WF_vars(Publish)
Atomic == /\ order = intent
          /\ (stage = "committed" => order /\ intent)
NoRollbackEffects == stage = "rolledBack" => ~order /\ ~intent /\ deliveries = <<>>
StableEventIds == \A index \in 1..Len(deliveries) : deliveries[index] = "event-1"
EventuallyDelivered == (stage = "committed") ~> (Len(deliveries) > 0)
====
```

```tlacfg Outbox.cfg =
SPECIFICATION Spec
INVARIANT Atomic NoRollbackEffects StableEventIds
PROPERTY EventuallyDelivered
```

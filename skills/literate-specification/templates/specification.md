# Model name — purpose

## Purpose, scope and boundaries

Describe the obligation, model boundary, and excluded responsibilities.

## Requirement and property intent traceability

List approved requirement and property-intent IDs with the corresponding model properties and exclusions.

## Actors and state ownership

Identify actors, shared and private state, durable owners, and trust boundaries.

## State and initialization

Describe variables, valid values, initialization, and assumed starting conditions.

## Actions, guards and transitions

For each action, explain its guard and observable state change. Link stable IDs from the manifest.

## Atomicity boundaries

Explain which changes happen together and which observations can interleave.

## Safety invariants

State forbidden states and effects using an oracle independent of the action guards.

## Liveness properties

State what eventually happens and under which progress conditions. Explain when no temporal property applies.

## Fairness assumptions

Name fairness assumptions and the actions they constrain. Explain any omission.

## Failure and recovery

Explain failure points, what survives, and recovery and retry behavior.

## Concurrency scenarios

Explain meaningful interleavings, synchronization, and intentionally excluded scenarios.

## Abstractions and bounds

Describe finite domains, abstraction choices, and search or execution bounds.

## Implementation observables

Map operations and state to independently observable HTTP, storage, messaging, or trace effects.

## Known limitations

Record unsupported semantics, missing checks, and limits of inference.

## Executable formal source

Replace this illustration with designated executable blocks. The example below is ordinary illustrative Markdown and does not produce a file.

```quint
// Insert a named output directive to produce executable source.
```

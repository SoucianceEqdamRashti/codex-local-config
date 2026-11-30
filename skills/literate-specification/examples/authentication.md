# Authentication — illustrative Quint model

## Purpose, scope and boundaries

Model the published illustrative product request requirements for one request against a fixed allowlist. HTTP parsing, hashing, and actual persistence are outside the model.

## Requirement and property intent traceability

`AUTH-DENIAL` → `AUTH-DENIAL-P1`; `AUTH-MULTIPLICITY` → `AUTH-MULTIPLICITY-P1`; `AUTH-FORMAT` → `AUTH-FORMAT-P1`; `AUTH-MEMBERSHIP` → `AUTH-MEMBERSHIP-P1`; `AUTH-ADMISSION` → `AUTH-ADMISSION-P1`; `AUTH-ISOLATION` → `AUTH-ISOLATION-P1`. The challenge shape is left to HTTP tests.

## Actors and state ownership

The caller chooses a request category and route. The API owns the result and the modeled durable write count.

## State and initialization

`request`, `status`, and `writes` start at idle, 0, and 0. `phase` separates selection and handling.

## Actions, guards and transitions

`selectRequest` selects parsed credential cardinality, format, membership, and route. `handle` decides, then records the response and write effect. `done` stutters after the response.

## Atomicity boundaries

`handle` is atomic at this abstraction. Partial handler execution is outside the chosen boundary.

## Safety invariants

`responseContract` enumerates forbidden successful responses for invalid inputs and the expected 200 for a seeded lookup. `deniedWrites` rules out a durable write for independently classified denials, including a denial that returns the wrong status.

## Liveness properties

No liveness requirement is modeled. The completed state stutters.

## Fairness assumptions

No scheduler fairness is assumed.

## Failure and recovery

Denials leave writes unchanged. Store failures and credential rotations are outside scope.

## Concurrency scenarios

One request is in flight. Multi-request interleavings are outside scope.

## Abstractions and bounds

Credential inputs are finite symbolic partitions. To expose a protected effect, the model assumes that a representative admitted create can return 201 and write one row. This is a witness for isolation, not an additional requirement or a checked create contract. The allowlist stays fixed for the request.

## Implementation observables

Map `status` to HTTP and `writes` to a test-observed durable row delta. Compare the seeded product body in implementation tests; the model records status only.

## Known limitations

Illustrative only. No raw transport, real credentials, rotations, product payloads, or database failure model.

## Executable formal source

```quint Authentication.qnt =
module Authentication {
  var request: { kind: str, lookup: bool }
  var phase: str
  var status: int
  var writes: int

  action init = all {
    request' = { kind: "none", lookup: true },
    phase' = "idle",
    status' = 0,
    writes' = 0,
  }

  action selectRequest = {
    nondet kind = Set("none", "many", "malformed", "unlisted", "listed").oneOf()
    nondet lookup = Set(true, false).oneOf()
    all {
      phase == "idle",
      request' = { kind: kind, lookup: lookup },
      phase' = "selected",
      status' = status,
      writes' = writes,
    }
  }
```

The next fragment continues the same module.

```quint Authentication.qnt +=
action handle = all {
    phase == "selected",
    request' = request,
    phase' = "done",
    status' = if (request.kind == "listed") if (request.lookup) 200 else 201 else 401,
    writes' = if (request.kind == "listed" and not(request.lookup)) 1 else writes,
  }
  action done = all {
    phase == "done",
    phase' = phase, request' = request, status' = status, writes' = writes,
  }
  action step = any { selectRequest, handle, done }

  val denies = Set("none", "many", "malformed", "unlisted").contains(request.kind)
  val responseContract = phase != "done" or all {
    not(denies) or status == 401,
    not(request.kind == "listed" and request.lookup) or status == 200,
  }
  val deniedWrites = not(denies) or writes == 0
}
```

Illustrative fence excluded from extraction:

```quint
// Status codes are observable at the HTTP boundary.
```

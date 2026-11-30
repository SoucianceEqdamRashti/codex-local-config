# Author a literate model

Use the [section template](../templates/specification.md). Keep its level-two titles exact and include prose under each section. The executable section can consist of designated source fences. Add useful level-three subsections. If a concern is outside scope, explain why. Place each approved requirement and property-intent ID used by the manifest in inline code in the traceability section.

Write for an architect. Describe who owns durable and request-local state, which actions may run concurrently, what enables them, what changes, and what an observer can tell. Describe transaction visibility as a boundary. Explain which steps can stop or retry and which outcomes can survive a failure. Record both abstract domains and checker bounds. Highlight follow-up obligations that need implementation tests.

Derive properties from the requirement intent and independent observations. Avoid reusing a branch guard as the sole oracle for the branch it controls. For example, check that an independently classified denied request leaves the observed row count unchanged, even if the modeled status is wrong. Review whether a property can actually fail under a meaningful controlled model mutation. Record exclusions and surviving mutations separately from the baseline.

Separate safety from liveness. Give each property a stable model ID, an executable symbol, and intent IDs. Describe fairness in terms of enabled actions and scheduler assumptions. A live external dependency is an explicit assumption. Check liveness only with a backend and configuration that support the property in question. Explain stuttering, deadlock treatment, and any intentionally terminal states.

The manifest records the scope, bounds, tooling configuration, observables, and all exact-byte inputs. A language check validates syntax or semantics within the language tool. A structural validator checks contracts and hashes. Semantic review checks model adequacy and independence. Bounded checking supplies evidence only for the checked model and bounds.

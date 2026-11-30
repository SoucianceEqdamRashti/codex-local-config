# Illustrative model inputs

Fixture IDs stand in for approved EARS and property-intent records. This directory uses the verification-plan contract and has no dependency on a literate-specification manifest.

| Requirement | Observable intent | Atomicity boundary |
| --- | --- | --- |
| REQ-AUTH | An unknown or revoked key produces zero protected effects | Key selection precedes the call. Authorization and the effect share one model step. Concurrent revocation is outside this fixture. |
| REQ-UPDATE | Each accepted increment contributes one update | Reads are separate from writes. Version comparison and the write share one step. |
| REQ-OUTBOX | A committed write retains an outbox row and is eventually published | The write and enqueue share one step. Publication can be delayed by stuttering. Weak fairness models eventual service when continuously enabled. |
| REQ-DELIVERY | Two deliveries of one event produce at most one consumer effect | The remembered identity and effect commit together. The fixture abstracts transport acknowledgement. |

Idle steps represent permitted delay. Baseline deadlock checks execute on all four graphs. Because Idle is always enabled, those checks do not establish progress. Outbox checks progress separately under its fairness assumption.

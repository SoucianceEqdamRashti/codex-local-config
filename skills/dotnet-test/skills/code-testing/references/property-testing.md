# Property-based obligations

Choose generators from the approved partitions. Compose correlated fields constructively, generate valid and invalid domains explicitly, and observe both acceptance and rejection effects. Mix boundary values into the generated distribution and test indispensable endpoints as dedicated examples. Use a mathematical oracle, a smaller independent reference model, or a separately specified relation. Avoid deriving expected values from the same implementation under test.

Use the project's existing compatible framework. Hedgehog generates structured cases and shrinks failures. Bogus supplies realistic fields such as names and descriptions. Seed Bogus instances locally when needed and keep those fields outside the oracle unless they are part of the obligation.

For stateful properties, generate command sequences with valid preconditions from the abstract state and a separate invalid-command partition. Apply the sequence to a fresh SUT and independent model, compare each observable step, and shrink the sequence and payload while maintaining feasibility. If the framework lacks state-machine primitives, generate shrinkable sequences and interpret them explicitly. Keep deterministic transition cases alongside generated properties.

Resolve the successful evaluation budget from riskProfiles.<profile>.propertyBasedIterations, using the highest applicable risk for a shared obligation. The example configures its fixture budget and counts successful evaluations separately. Record discards independently and treat exhaustion as unmet evidence. Capture the configured seed or engine-provided seed and size, generator/framework version, successful evaluations, discard count, and minimized failing example. Re-run a failure with the engine's replay API (Hedgehog Recheck for the installed version). Check in the minimal failing case as a deterministic regression under the same obligation, and keep the original generator and oracle.

[Hedgehog .NET documentation](https://hedgehogqa.github.io/fsharp-hedgehog/)

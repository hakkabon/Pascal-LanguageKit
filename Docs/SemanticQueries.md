# Pascal's retained semantic index

`PascalSemanticModel` builds one final, immutable `ToolingSemanticIndex` in its
initializer. Navigation and completion reuse its lookup dictionaries instead of
rebuilding the projection on each query. Old analysis values retain their own
index after subsequent session edits; no mutable lazy cache is introduced.

The temporary declaration-only index used while binding is separate. The final
index includes completed references, their roles and record scopes. Grammar-owned
declaration extraction, binding, recovery and reuse accounting are unchanged.

Tests check final symbol/scope/reference correspondence and snapshot isolation.
The existing scope, record navigation, completion and recovery suites remain the
behavioral contracts. This change uses existing Language-Tooling APIs and can be
released independently of PL/0's new reference-only query. ModEdit currently uses
a local Pascal edit for integration testing; no release is published here.

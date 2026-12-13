# experiments

Throwaway M0 validation code — probe programs, reduction reproducers,
and comparison drivers produced by the feasibility issues. Code here is
not library API: it is allowed to be rough, but every result it produces
must be recorded under `docs/results/` with its exact toolchain pin.

Nothing in `lib/` may depend on anything in `experiments/`. When an
experiment proves a behavior the library needs, the behavior gets an
issue and lands in `lib/` as reviewed implementation.

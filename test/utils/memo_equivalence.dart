/// The memo equivalence check for root tests (§spec:memoized-derivations).
///
/// The check lives in `rove_application` so package tests above it share
/// one copy; this file re-exports it beside the other root test utilities.
library;

export 'package:rove_application/testing.dart'
    show
        LongRunningDerivation,
        MemoDivergence,
        MemoInput,
        MemoLink,
        checkLongRunningDerivation,
        checkMemoEquivalence,
        memoCheckSteps;

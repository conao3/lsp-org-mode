# CI execution time

One conditional saving in .github/workflows/ci.yml. The push and pull_request triggers can each launch the six-version matrix for the same branch update. Repeated pushes can also leave older runs executing. Cancel superseded runs within the same workflow, event and PR number or branch ref using concurrency with cancel-in-progress. Keep push and PR validation distinct.

At the measured median of 3.048267102 seconds per make check, cancelling one stale matrix before its check steps saves an estimated 18.290 seconds of aggregate check execution if all six lanes cost the VM median. One unfinished lane with half its check left saves about 1.524 seconds. No overlap saves zero. These are local projections, excluding checkout, setup and queue time. Hosted version timings and overlap frequency are unknown.

No explicit timeout-minutes. A job timeout would bound hangs, with zero normal-run savings. No explicit cache, dependency installation loop, --max-jobs 1 or repeated build within a lane. The dependency is a pinned submodule and make check compiles once via test. No measured case for caching the five compiled files. No workflow or actions.lock change required.

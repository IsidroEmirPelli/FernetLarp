# Compare frame timing windows

On the FernetLarp Windows build, start a short session with `Medir MS.cmd`
and use the same camera and route for the comparison. The launcher saves a
separate `logs/ms-<date>-<time>-<pid>/play.log.err` during play and merges
it into `play.log` in that directory on exit. It uses the existing settings,
cache and RAM guard. GPU timestamps add overhead, so use the normal launcher
for playing and compare like-for-like profiling runs.

For upload analysis, look for `the copy queue per frame` and
`the fed graphics heap's copies by where they lie` in the profiling log.
The latter reports which destinations touch and how often the matching
upload ranges also touch. These are candidates for batching. A reported
gap behind a copy wait includes scheduling and submission latency, so it
does not measure the duration of transfers alone.

The combined upload path logs input range counts and CPU wall time spent
gathering copies and then planning, recording and submitting them through
the copy fence signal. The CSV reports these as batch_inputs, batch_gather_ms
and batch_send_ms. Each window averages the available one-second samples
before its presentation summary. The JSON weights those estimates by window
frame count. Missing samples stay unknown. The times overlap the CPU
preparation metric and do not indicate when the GPU finished the transfers.

Run with Python 3.9 or newer. Give the log, a start (inclusive), an end
(exclusive) and a new output stem. Use the same scene and settings for each run.

    python frame_report.py run.log 2026-01-01T09:00:00-03:00 2026-01-01T12:02:00Z sample
    python -m unittest

This example selects two minutes starting at noon UTC. Both boundaries and
the presentation summary timestamps must include `Z` or a numeric offset
such as `+05:30`. Fractions of a second may contain up to six digits. The
tool compares instants in UTC and writes UTC timestamps ending in `Z`.
It rejects missing offsets, invalid timestamps and empty or reversed intervals.

The CSV keeps individual reports, selected by the timestamp of the presentation
summary. The JSON gives FPS from frame-weighted milliseconds, the median of
window P95 values, the median of available window P99 values and the largest
reported interval. Check `windows_with_p99` for coverage on older logs.
Full-run percentiles cannot be reconstructed from window percentiles.
Boundaries select whole reports. The graphics and compute queues may overlap.
Do not add their times to estimate end-to-end latency.

Optional GPU columns need `LARP_CARD_TIMES=1` and a matching frame count.
The logger lists only the heaviest zones. A missing zone stays unknown and
coverage counts reports containing each metric. Queue waits may overlap.

When the log includes the card-memory summary, the CSV also records per-window
VRAM and shared GPU-memory use and budgets. The JSON reports peak VRAM and
shared-memory use, their peak budget percentages, and per-field coverage.

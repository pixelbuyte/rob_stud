# Review and error-correction protocol v1.0

There is no automatic link between Claude and Gemini (or between sessions). The loop runs through files.

1. **Submit:** the builder writes `18_GEMINI_HANDOFF/submissions/<milestone>_<YYYYMMDD>_<n>.md` listing: outputs (paths),
   commands run with real output excerpts, validation report path, renders (fixed camera list), known deviations.
2. **Review:** the reviewer checks against the data and specs and writes
   `18_GEMINI_HANDOFF/reviews/<same name>_REVIEW.md` with numbered findings: `R-<n> [BLOCKER|MAJOR|MINOR] file/object -
   problem - evidence - expected (spec ref) - fix`.
   Checklist: geography matches JSON (overlay renders on the code master map); dimensions and grid; tier rules;
   doorways/stairs pass the capsule test; budgets per cell; one material per export; tris <= 20k; pivots; naming;
   no real-world landmark copies; no empty shells near streets; build log honest (commands + outputs present).
3. **Fix:** the builder fixes BLOCKER then MAJOR findings, re-runs validation, resubmits as `_<n+1>`.
4. **Accept:** the review marks `ACCEPTED`; the builder moves the task to `COMPLETED_TASKS.json` and updates
   `PROJECT_STATE.md`.
5. **Escalate:** anything needing Studio, git or `src/` goes to the main BLACKLINE session as a single message with paths.

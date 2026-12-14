# CLAUDE.md

Read and follow [CONTRIBUTING.md](CONTRIBUTING.md) before any change: the README rule, the commit conventions, the code review criteria and the pull request checklist.

## Review before a pull request

After the last change, review the whole diff against the code review criteria of CONTRIBUTING.md. Review it again after every change made during the review.

- **No regression in GPU, memory or CPU cost at rest: this comes first.** A changed default turns on no costly effect that was off (blur, animations, shadows, glass), and nothing new starts with the session (autostart command, service, watcher). When the change touches one of these, measure before and after, and put both figures in the pull request description
- Correctness, edge cases and error paths included
- Nothing runs when the feature is off, and defaults are unchanged
- Tests cover the change and pass; README and docs match the code

@CONTRIBUTING.md

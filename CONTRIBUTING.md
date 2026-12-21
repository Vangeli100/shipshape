# Contributing

Thanks for helping make Shipshape better!

- **Wrong or missed result?** Open an issue with the check ID and a few lines of code, or post in the
  bug-reports forum on [Discord](https://discord.gg/Nwfknayewn).
- **Ideas** for new checks are welcome as issues or in Discord's suggestions forum.
- **Code:** the rules live in `src/Rules.luau`. Every rule needs a test in `tests/` that shows it flags the
  risky code and leaves the safe version alone. Run the tests before opening a pull request:

  ```sh
  luau tests/run.luau
  python3 tests/run_fixtures.py
  python3 tests/run_cli.py
  python3 tests/safety_check.py
  ```

- Shipshape must stay safe to install: no web requests, no outside code, no purchases or teleports.
  The safety check fails the build if any of those appear.

By contributing you agree your work is released under the [MIT license](LICENSE).

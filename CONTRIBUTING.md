# Contributing

1. Read [`SPECIFICATION.md`](SPECIFICATION.md). Check every element, attribute and built-in number format against ECMA-376, not memory or sample files.
2. Work one milestone at a time, in small pull requests.
3. Add tests that assert values, kinds, canonical text, error classes and positions. Every bug fix gets a regression test.
4. Run `bundle exec rake test` before opening a pull request.
5. Fixtures are synthetic and built in code, with made-up names and values. Document any checked-in binary fixture in `test/fixtures/README.md`.
6. Do not copy the ECMA-376 schemas, or parts of them, into the repository.
7. Keep the README honest about what works and what is planned.

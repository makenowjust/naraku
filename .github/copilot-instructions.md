# Copilot instructions for Naraku

Naraku is a Ruby/Onigmo-compatible regular expression engine implemented in C.

## Project structure

- `include/`
  - Public headers (`naraku_syntax.h`, `naraku_error.h`, encoding interfaces, node definitions).
- `src/`
  - Core implementation (C99, no dependency on Ruby):
    - parser/lexer: `src/parse.c`
    - errors/warnings: `src/error.c`
    - schemes (bytes and codes): `src/scheme.c`
    - charsets and encodings: `src/charset_*.c`, `src/encoding.c`, `src/prop.c`
    - node handling: `src/node.c`
- `ext/naraku/`, `lib/`
  - CRuby extension used as the entry point of the tests (like Prism's `ext/prism`).
- `ruby-prototype/`
  - Ruby-side prototyping code (VM/compiler experiments and bridge utilities).
  - `ruby-prototype/lib/naraku_ruby/`: CRuby-side helper code; calls Naraku through the CRuby extension.
  - `ruby-prototype/test/`: prototype tests (run via top-level Rake task).
- `test/`
  - Minitest tests on the reference Ruby (`tools/reference_ruby.rb`); they compare Naraku with CRuby in the same process.

## Current implementation status

- Implemented:
  - encoding layer (multiple encodings)
  - parser/lexer and AST construction
  - parser warning callback pipeline to Ruby
- In progress:
  - regex VM/compiler prototyping in Ruby
- Not implemented yet:
  - production VM/compiler in C

## Build and test commands

- List tasks:
  - `bundle exec rake -T`
- Build the library:
  - `bundle exec rake naraku:build_lib`
- Tests (on the reference Ruby):
  - `REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake naraku:test_cruby`
  - with ASan: `REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake naraku:test_cruby_asan`
- Ruby prototype test:
  - `REFERENCE_RUBY="mise exec ruby@4.0.10 -- ruby" bundle exec rake ruby_prototype:test`
- Lint:
  - `bundle exec rake lint`
- Format (C + Ruby):
  - `bundle exec rake format`

## Parser/lexer implementation guidance

- Prefer Onigmo-compatible behavior unless divergence is explicitly requested.
- Error reporting quality is important:
  - set both `offset` and `length` (span),
  - use meaningful ranges when possible, not only point offsets.
- For new parser errors/warnings:
  - update enums in `include/naraku_error.h`,
  - add message in `src/error.c`,
  - add/adjust parser tests in `test/parser_test.rb`.
- Keep explicit boundary checks at call sites (`parser->pattern_bytes < parser->pattern_bytes_end`) where context-specific errors are required.
- `peek()` includes a defensive end-of-pattern check as a fallback safety net.
- When adding parsing branches that inspect a “next token” (options/groups/char-class/escapes), ensure end-of-pattern is handled before `peek()`/`consume()`.

## CRuby extension guidance

- `Naraku::Parser.new` options are wired through:
  - `lib/naraku/parser.rb` -> `_new`
  - `ext/naraku/parser.c` -> `nk_parser_options_t`
- Keep Ruby Proc callbacks alive (e.g., the warning callback is marked by the parser object) to avoid GC issues.
- Do not let a Ruby exception jump over Naraku's frames (the warning callback uses `rb_protect`).
- Parse errors exposed to Ruby should preserve `offset`/`length` from parser error span fields.
- The core in `include/` and `src/` must not depend on Ruby.

## Testing expectations

- Add regression tests for every parser bug fix (especially span and boundary bugs).
- For warning behavior, test both message and `(offset, length)`.
- Compare with the reference Ruby in the same process where possible, and list intended differences explicitly.

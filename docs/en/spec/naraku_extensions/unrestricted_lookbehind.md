---
translation: ../../../ja/spec/naraku_extensions/unrestricted_lookbehind.md
translation_sha256: dd468fe90948c6d9494053a9e898d620680a9c71e91fc68489f5ae1b0e930a59
---
# Unrestricted lookbehind

## Current Onigmo/Ruby behavior

A lookbehind of Onigmo can be written only when its contents can be decomposed into fixed-length alternatives.
How far it can be written depends on the implementation, and is hard to understand.

```ruby
/(?<=foo|bar|buzz)x/      # can be written
Regexp.new('(?<=fo+)x')   # => RegexpError (invalid pattern in look-behind)
Regexp.new('(?<=\X)x')    # => RegexpError (invalid pattern in look-behind)
/(?<a>ab|cd)(?<=a\g<a>a|bb)/            # can be written
Regexp.new('(?<a>ab|c)(?<=a\g<a>a|bb)') # => RegexpError
```

## Naraku's behavior

A lookbehind reads its contents backward from the position of the lookbehind ([Rules of matching](../matching.md#direction-of-reading)).
The length of its contents has no limit, and `\X`, repetitions, back references and subexpression calls can also be written in it ([Characters](../characters.md#grapheme-clusters), test case `gc_backward`).

## Rationale

This syntax is an error now, so no pattern that works now changes.
There are also many implementations that have unrestricted lookbehind, such as JavaScript.

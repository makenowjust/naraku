# frozen_string_literal: true

module Naraku
  # A scheme: how to read the characters of a text from its bytes. The methods
  # take a text as a String of its bytes, and a character as its code: a code
  # point in a Unicode scheme, and the bytes as a big-endian integer in the
  # others.
  # @defgroup schemes The schemes
  # @defgroup properties The properties
  # @defgroup characters The characters
  # @group characters
  class Scheme
    CHAR_STATUSES = {
      C::CHAR_VALID => :valid, C::CHAR_INVALID => :invalid, C::CHAR_INCOMPLETE => :incomplete
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    ENCODE_STATUSES = {
      C::ENCODE_OK => :ok, C::ENCODE_INVALID_CODE => :invalid_code, C::ENCODE_OUT_OF_RANGE => :out_of_range,
      C::ENCODE_NO_ROOM => :no_room
    }.then { |names| Array.new(names.size) { names.fetch(it) } }.freeze

    private_constant :CHAR_STATUSES, :ENCODE_STATUSES

    # A character that `Naraku::Scheme#next` reads (`nk_char_t`).
    # @defgroup members Members
    # @group members
    Char = Data.define(
      :status, #: :valid | :invalid | :incomplete
      # The number of the bytes to advance; the minimum unit of the scheme for
      # an invalid or incomplete character.
      :len, #: Integer
      # 0 unless the status is `:valid`.
      :code, #: Integer
      # The number of the missing bytes of an `:incomplete` character, and 0
      # for the other statuses.
      :missing #: Integer
    )

    # What `Naraku::Scheme#scan` tells of a text (`nk_scan_t`).
    # @defgroup members Members
    # @group members
    Scan = Data.define(
      # Whether all the bytes are ASCII characters, in an ASCII-compatible
      # scheme.
      :ascii, #: bool
      # The offset of the first invalid or incomplete character, in bytes, and
      # the length of the text if there is none.
      :first_invalid #: Integer
    )

    # The result of `Naraku::Scheme#encode` (`nk_encode_t`).
    # @defgroup members Members
    # @group members
    Encode = Data.define(
      :status, #: :ok | :invalid_code | :out_of_range | :no_room
      # The number of the written bytes, 0 unless the status is `:ok`; without
      # a capacity, the number of the bytes that the code would take.
      :len, #: Integer
      # The written bytes, empty unless the status is `:ok`; `nil` without a
      # capacity.
      :bytes #: String?
    )

    # A value of `nk_scheme_t`.
    # @group schemes
    attr_reader :c_scheme #: Integer

    def initialize(c_scheme, name)
      @c_scheme = c_scheme
      @name = name
      @info = C.scheme_info(c_scheme).freeze
    end

    def self.new(c_scheme, name) = super.freeze
    private_class_method :new

    # @group schemes
    # rubocop:disable Naming/VariableNumber
    SINGLE_BYTE = new(C::SCHEME_SINGLE_BYTE, :SINGLE_BYTE)
    US_ASCII = new(C::SCHEME_US_ASCII, :US_ASCII)
    UTF_8 = new(C::SCHEME_UTF_8, :UTF_8)
    WTF_8 = new(C::SCHEME_WTF_8, :WTF_8)
    CESU_8 = new(C::SCHEME_CESU_8, :CESU_8)
    UTF_16LE = new(C::SCHEME_UTF_16LE, :UTF_16LE)
    UTF_16BE = new(C::SCHEME_UTF_16BE, :UTF_16BE)
    WTF_16LE = new(C::SCHEME_WTF_16LE, :WTF_16LE)
    WTF_16BE = new(C::SCHEME_WTF_16BE, :WTF_16BE)
    UTF_32LE = new(C::SCHEME_UTF_32LE, :UTF_32LE)
    UTF_32BE = new(C::SCHEME_UTF_32BE, :UTF_32BE)
    SHIFT_JIS = new(C::SCHEME_SHIFT_JIS, :SHIFT_JIS)
    EUC_JP = new(C::SCHEME_EUC_JP, :EUC_JP)
    EUC_KR = new(C::SCHEME_EUC_KR, :EUC_KR)
    EUC_TW = new(C::SCHEME_EUC_TW, :EUC_TW)
    BIG5 = new(C::SCHEME_BIG5, :BIG5)
    BIG5_HKSCS = new(C::SCHEME_BIG5_HKSCS, :BIG5_HKSCS)
    BIG5_UAO = new(C::SCHEME_BIG5_UAO, :BIG5_UAO)
    GBK = new(C::SCHEME_GBK, :GBK)
    CP949 = new(C::SCHEME_CP949, :CP949)
    GB18030 = new(C::SCHEME_GB18030, :GB18030)
    EMACS_MULE = new(C::SCHEME_EMACS_MULE, :EMACS_MULE)
    # rubocop:enable Naming/VariableNumber

    BY_C_SCHEME = constants.map { const_get(it) }.grep(self).to_h { [it.c_scheme, it] }.freeze
    private_constant :BY_C_SCHEME

    # The scheme of the value `c_scheme` of `nk_scheme_t`.
    # @group schemes
    #: (Integer c_scheme) -> Scheme
    def self.from_c(c_scheme) = BY_C_SCHEME.fetch(c_scheme)

    # The minimum length of a character, in bytes.
    # @group properties
    #: () -> Integer
    def min_len
      @info[:min_len]
    end

    # The maximum length of a character, in bytes.
    # @group properties
    #: () -> Integer
    def max_len
      @info[:max_len]
    end

    # A first byte below it is a single-byte character.
    # @group properties
    #: () -> Integer
    def single_byte_below
      @info[:single_byte_below]
    end

    # Whether the bytes 0x00..0x7F are the ASCII characters
    # (`NK_SCHEME_FLAG_ASCII_COMPATIBLE`).
    # @group properties
    #: () -> bool
    def ascii_compatible?
      flag?(C::SCHEME_FLAG_ASCII_COMPATIBLE)
    end

    # Whether the codes are the code points of Unicode
    # (`NK_SCHEME_FLAG_UNICODE_CODES`).
    # @group properties
    #: () -> bool
    def unicode?
      flag?(C::SCHEME_FLAG_UNICODE_CODES)
    end

    # Whether all the characters have the same length
    # (`NK_SCHEME_FLAG_FIXED_WIDTH`).
    # @group properties
    #: () -> bool
    def fixed_width?
      flag?(C::SCHEME_FLAG_FIXED_WIDTH)
    end

    # Whether the bytes near a position decide the head of the character there
    # (`NK_SCHEME_FLAG_SELF_SYNC`).
    # @group properties
    #: () -> bool
    def self_sync?
      flag?(C::SCHEME_FLAG_SELF_SYNC)
    end

    # Whether finding the head of a character needs the parity from the start
    # of the text (`NK_SCHEME_FLAG_BACK_NEEDS_START`).
    # @group properties
    #: () -> bool
    def back_needs_start?
      flag?(C::SCHEME_FLAG_BACK_NEEDS_START)
    end

    # Whether finding the head of a character may scan back to the start of
    # the text (`NK_SCHEME_FLAG_BACK_LINEAR`).
    # @group properties
    #: () -> bool
    def back_linear?
      flag?(C::SCHEME_FLAG_BACK_LINEAR)
    end

    # Whether the scheme is declared but not implemented yet
    # (`NK_SCHEME_FLAG_UNIMPLEMENTED`).
    # @group properties
    #: () -> bool
    def unimplemented?
      flag?(C::SCHEME_FLAG_UNIMPLEMENTED)
    end

    # Whether, with the compat charset, `\p{...}` accepts the names of the
    # Japanese scripts besides the POSIX ones
    # (`NK_SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES`).
    # @group properties
    #: () -> bool
    def compat_jis_script_names?
      flag?(C::SCHEME_FLAG_COMPAT_JIS_SCRIPT_NAMES)
    end

    # Whether the byte `byte` is a single-byte character by itself
    # (`nk_scheme_info_is_single_byte_char`), not always one below
    # `single_byte_below`.
    # @group properties
    #: (Integer byte) -> bool
    def single_byte_char?(byte)
      C.scheme_info_is_single_byte_char(@info, byte)
    end

    # Whether the byte `byte` can be a byte other than the first byte of a
    # character (`nk_scheme_can_be_non_first_byte`).
    # @group properties
    #: (Integer byte) -> bool
    def can_be_non_first_byte?(byte)
      C.scheme_can_be_non_first_byte(@c_scheme, byte)
    end

    # The character at the head of the text `bytes` (`nk_scheme_next`).
    #: (String bytes) -> Char
    def next(bytes)
      char = C.scheme_next(@c_scheme, bytes)
      Char.new(status: CHAR_STATUSES[char[:status]], len: char[:len], code: char[:code], missing: char[:missing])
    end

    # Whether all the characters of the text `bytes` are valid, and where the
    # first one that is not is (`nk_scheme_scan`).
    #: (String bytes) -> Scan
    def scan(bytes)
      result = C.scheme_scan(@c_scheme, bytes)
      Scan.new(ascii: result[:ascii], first_invalid: result[:first_invalid])
    end

    # The number of the characters of the text `bytes`, an invalid unit
    # counted as one character (`nk_scheme_count`).
    #: (String bytes) -> Integer
    def count(bytes)
      C.scheme_count(@c_scheme, bytes)
    end

    # The offset of the character at the index `index` of the text `bytes`,
    # as `count` counts them (`nk_scheme_offset_of`).
    #: (String bytes, Integer index) -> Integer
    def offset_of(bytes, index)
      C.scheme_offset_of(@c_scheme, bytes, index)
    end

    # The length of the maximal invalid subpart at the head of the text
    # `bytes`, as `String#scrub` replaces it, or 0 when the character there is
    # valid (`nk_scheme_invalid_span`).
    #: (String bytes) -> Integer
    def invalid_span(bytes)
      C.scheme_invalid_span(@c_scheme, bytes)
    end

    # The offset of the head of the character that covers the byte at the
    # position `pos` of the text `bytes` (`nk_scheme_char_head`). For a broken
    # text, it may not agree with the characters that `next` reads.
    #: (String bytes, Integer pos) -> Integer
    def char_head(bytes, pos)
      C.scheme_char_head(@c_scheme, bytes, pos)
    end

    # Encodes the code `code` into a buffer of `cap` bytes (`nk_scheme_encode`).
    # With `cap` `nil`, nothing is written.
    #: (Integer code, ?cap: Integer?) -> Encode
    def encode(code, cap: C::SCHEME_MAX_CHAR_LEN)
      result, bytes = C.scheme_encode(@c_scheme, code, cap)
      Encode.new(status: ENCODE_STATUSES[result[:status]], len: result[:written], bytes:)
    end

    # @group schemes
    #: () -> String
    def inspect
      "#<Naraku::Scheme #{@name}>"
    end

    private

    def flag?(flag)
      @info[:flags].anybits?(flag)
    end
  end
end

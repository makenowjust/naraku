# frozen_string_literal: true

require 'json'

# The CRuby extension of Naraku (`ext/naraku`, built by `rake naraku:build_ext`).
root = File.expand_path('../../..', __dir__)
[File.join(root, 'build/ext'), File.join(root, 'lib')].each do |path|
  $LOAD_PATH.unshift(path) unless $LOAD_PATH.include?(path)
end
require 'naraku'

module NarakuRuby
  class BridgeError < StandardError; end

  class BridgeResponseError < BridgeError
    def initialize(response)
      super(response[:message_full] || response[:message])
      @response = response
    end

    attr_reader :response
  end

  # Calls Naraku's C parser and encoding API through the CRuby extension.
  #
  # The requests and the responses keep the JSON shapes of the former mruby
  # bridge (they go through JSON, so the keys become symbols).
  class NativeBridge
    def initialize(handler, use_cache: false)
      @handler = handler
      @use_cache = use_cache
      @cache = {}
    end

    def execute(request)
      request = JSON.parse(JSON.generate(request))
      cache_key = JSON.generate(request) if @use_cache
      return deep_copy(@cache[cache_key]) if @use_cache && @cache.key?(cache_key)

      response = JSON.parse(JSON.generate(@handler.call(request)), symbolize_names: true)
      raise BridgeResponseError, response[:error] unless response[:ok]

      @cache[cache_key] = response[:data] if @use_cache
      deep_copy(response[:data])
    end

    def clear_cache!
      @cache.clear
    end

    private

    def deep_copy(obj)
      Marshal.load(Marshal.dump(obj))
    end
  end

  module NativeHandlers
    module_function

    def parse(request)
      warnings = []
      options = request['options'].transform_keys(&:to_sym)
      if options.delete(:enable_warning)
        options[:warning_func] = lambda do |warning, offset, length|
          warnings << {
            'warning_code' => warning,
            'message' => Naraku.warning_message(warning),
            'offset' => offset,
            'length' => length,
          }
        end
      end
      options[:fold_flags] = options[:fold_flags].map(&:to_sym) if options[:fold_flags].is_a?(Array)

      parser = Naraku::Parser.new(Naraku::Encoding::UTF_8, request['pattern'], **options)
      node = parser.parse
      parser.postprocess(node) if request['postprocess']

      parser_info = {
        'num_capture_groups' => parser.num_capture_groups,
        'has_named_captures' => parser.has_named_captures,
      }
      if request['postprocess']
        parser_info['capture_entries'] = parser.capture_entries
        parser_info['capture_names_map'] = parser.capture_names_map
      end

      { 'ok' => true, 'data' => { 'node' => node.to_h, 'parser_info' => parser_info, 'warnings' => warnings } }
    rescue Naraku::ParseError => e
      {
        'ok' => false,
        'error' => {
          'error_code' => e.error_code,
          'message' => Naraku.error_message(e.error_code),
          'message_full' => e.message,
          'offset' => e.offset,
          'length' => e.length,
          'class' => 'Naraku::ParseError',
          'warnings' => warnings,
        },
      }
    rescue StandardError => e
      { 'ok' => false, 'error' => { 'message' => e.message, 'class' => e.class.to_s, 'warnings' => warnings } }
    end

    def encoding(request)
      enc = Naraku::Encoding::UTF_8
      fold_flags = (request['fold_flags'] || []).map { it.is_a?(String) ? it.to_sym : it }

      result =
        case request['method']
        when 'case_fold'
          enc.fold(request['code'], *fold_flags)
        when 'expand_case_unfold'
          items = enc.unfold(request['codes'], *fold_flags)
          items.empty? ? nil : items.map { |len, code| { 'folded_codes_len' => len, 'unfolded_code' => code } }
        when 'iterate_case_fold'
          items = []
          enc.each_fold(*fold_flags) { |code, folded| items << { 'code' => code, 'folded_codes' => folded } }
          items
        when 'char_prop_code_range'
          char_prop = request['char_prop']
          enc.prop_ranges(char_prop.is_a?(Integer) ? char_prop : char_prop.to_s).map { { 'begin' => it.begin, 'end' => it.end } }
        else
          raise ArgumentError, "unknown method: #{request['method'].inspect}"
        end

      { 'ok' => true, 'data' => result }
    rescue StandardError => e
      { 'ok' => false, 'error' => { 'message' => e.message, 'class' => e.class.to_s } }
    end
  end
end

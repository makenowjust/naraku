# frozen_string_literal: true

require_relative 'ucd'
require_relative 'range_set'

module Unicode
  # The boundaries of the extended grapheme clusters (UAX #29, "Grapheme
  # Cluster Boundary Rules") as a deterministic automaton over the classes of
  # the characters:
  #
  # - A class is a combination of the values that the rules look at:
  #   Grapheme_Cluster_Break (GraphemeBreakProperty.txt),
  #   Extended_Pictographic (emoji-data.txt) and Indic_Conjunct_Break
  #   (DerivedCoreProperties.txt). The combinations that no character has are
  #   not classes.
  # - Each rule is written as in UAX #29: a regular expression of the text
  #   before the position (matched at its end, from the start of the text
  #   `sot`), whether the position is a boundary, and the set of the classes of
  #   the character after the position. The first rule that applies decides.
  # - The automaton reads the classes of the text after `sot`. Its state is
  #   the set of the states of the automata of the left sides (as the
  #   automata of `.* LEFT`, all at once), and the states that decide every
  #   position in the same way are merged (the minimal automaton). The state
  #   after `sot` is the state 0.
  # - A transition gives the decision for the position before the character
  #   and the state after it: `(break << 7) | next state`.
  class GraphemeRules
    GCB_VALUES = %w[Other CR LF Control Extend ZWJ Regional_Indicator Prepend SpacingMark L V T LV LVT].freeze
    INCB_VALUES = %w[None Consonant Extend Linker].freeze

    # A class: the value of Grapheme_Cluster_Break, Extended_Pictographic and
    # the value of Indic_Conjunct_Break.
    CharClass = Struct.new(:gcb, :ext_pict, :incb) do
      def name
        [gcb, ext_pict ? 'ExtPict' : nil, incb == 'None' ? nil : "InCB_#{incb}"].compact.join('_')
      end
    end

    SOT = :sot

    attr_reader :classes, :class_of, :states, :transitions, :sync_states, :state_examples

    def initialize(version)
      load_classes(version)
      build_automaton
    end

    # The class of a code point (an index of `classes`).
    def class_index(code) = @class_of.fetch(code, @default_class)

    private

    # ------------------------------------------------------------------------
    # Classes
    # ------------------------------------------------------------------------

    def load_classes(version)
      gcb = UCD.load_grapheme_cluster_breaks(version)
      unknown = gcb.keys - GCB_VALUES
      raise "unknown values of Grapheme_Cluster_Break: #{unknown.join(', ')}" unless unknown.empty?

      ext_pict = UCD.load_emoji_props(version).fetch('Extended_Pictographic')
      _, incb = UCD.load_core_props(version)
      unknown = incb.keys - INCB_VALUES
      raise "unknown values of Indic_Conjunct_Break: #{unknown.join(', ')}" unless unknown.empty?

      # The properties of each code point that differs from the defaults
      # (Other, not Extended_Pictographic, InCB None).
      gcb_of = {}
      gcb.each { |value, set| set.each_range { |r| r.each { gcb_of[it] = value } } }
      ext = {}
      ext_pict.each_range { |r| r.each { ext[it] = true } }
      incb_of = {}
      incb.each do |value, set|
        next if value == 'None'

        set.each_range { |r| r.each { incb_of[it] = value } }
      end

      default = CharClass.new('Other', false, 'None')
      @classes = [default]
      index = { default => 0 }
      @class_of = {}
      (gcb_of.keys | ext.keys | incb_of.keys).sort.each do |code|
        c = CharClass.new(gcb_of.fetch(code, 'Other'), ext.fetch(code, false), incb_of.fetch(code, 'None'))
        @class_of[code] = index[c] ||= (@classes << c).size - 1
      end
      @default_class = 0
      # Order the classes as their first appearance from the code point 0 (CR,
      # LF and Control first), for a stable output.
      order = [0, *@class_of.sort.map(&:last)].uniq
      remap = order.each_with_index.to_h
      @classes = order.map { @classes[it] }
      @class_of.transform_values! { remap[it] }
    end

    # The set of the indexes of the classes that satisfy the block.
    def classes_where(&) = @classes.each_index.select { yield @classes[it] }.to_set

    # ------------------------------------------------------------------------
    # The rules
    # ------------------------------------------------------------------------

    # Regular expressions over the symbols (the indexes of the classes, and
    # SOT): [:set, Set], [:seq, a, b, ...], [:alt, a, b, ...], [:star, a].
    def set(symbols) = [:set, symbols.to_set]
    def seq(*items) = [:seq, *items]
    def alt(*items) = [:alt, *items]
    def star(item) = [:star, item]
    def gcb(*values) = classes_where { values.include?(it.gcb) }
    def incb(*values) = classes_where { values.include?(it.incb) }

    # The rules of UAX #29 for the extended grapheme clusters: [name, left,
    # break?, right]. GB1 and GB2 (the start and the end of the text are
    # boundaries) are not in the automaton: the operations decide them.
    def rules
      all = @classes.each_index.to_set
      any = seq # the empty text: the rule applies after anything
      ri = gcb('Regional_Indicator')
      [
        ['GB3', set(gcb('CR')), false, gcb('LF')],
        ['GB4', set(gcb('Control', 'CR', 'LF')), true, all],
        ['GB5', any, true, gcb('Control', 'CR', 'LF')],
        ['GB6', set(gcb('L')), false, gcb('L', 'V', 'LV', 'LVT')],
        ['GB7', set(gcb('LV', 'V')), false, gcb('V', 'T')],
        ['GB8', set(gcb('LVT', 'T')), false, gcb('T')],
        ['GB9', any, false, gcb('Extend', 'ZWJ')],
        ['GB9a', any, false, gcb('SpacingMark')],
        ['GB9b', set(gcb('Prepend')), false, all],
        # GB9c of Unicode 18.0 looks back only to the last linker (up to 17.0,
        # it was `Consonant [Extend Linker]* Linker [Extend Linker]*`): a
        # consonant joins the linker before it whatever precedes the linker,
        # also a linker of the class Other that begins a cluster.
        ['GB9c', seq(set(incb('Linker')), star(set(incb('Extend')))), false, incb('Consonant')],
        ['GB11', seq(set(classes_where(&:ext_pict)), star(set(gcb('Extend'))), set(gcb('ZWJ'))), false,
         classes_where(&:ext_pict)],
        ['GB12', seq(set([SOT]), star(seq(set(ri), set(ri))), set(ri)), false, ri],
        ['GB13', seq(set(all - ri), star(seq(set(ri), set(ri))), set(ri)), false, ri],
        ['GB999', any, true, all],
      ]
    end

    # ------------------------------------------------------------------------
    # The automaton
    # ------------------------------------------------------------------------

    # A nondeterministic automaton (Thompson's construction): `@edges[s]` are
    # [symbols or nil (an empty move), target].
    def new_state = (@edges << []).size - 1

    def compile(re)
      case re[0]
      when :set
        s = new_state
        t = new_state
        @edges[s] << [re[1], t]
        [s, t]
      when :seq
        s = new_state
        t = s
        re[1..].each do |item|
          a, b = compile(item)
          @edges[t] << [nil, a]
          t = b
        end
        [s, t]
      when :alt
        s = new_state
        t = new_state
        re[1..].each do |item|
          a, b = compile(item)
          @edges[s] << [nil, a]
          @edges[b] << [nil, t]
        end
        [s, t]
      when :star
        s = new_state
        t = new_state
        a, b = compile(re[1])
        @edges[s] << [nil, a] << [nil, t]
        @edges[b] << [nil, a] << [nil, t]
        [s, t]
      else
        raise "unknown regular expression: #{re.inspect}"
      end
    end

    def closure(states)
      result = states.to_set
      stack = states.to_a.dup
      until stack.empty?
        @edges[stack.pop].each do |symbols, t|
          next unless symbols.nil? && !result.include?(t)

          result << t
          stack << t
        end
      end
      result
    end

    # The states after reading `symbol` from `states`, with the starts of the
    # left sides again (each left side is matched at the end of the text).
    def move(states, symbol)
      targets = states.flat_map { |s| @edges[s].filter_map { |symbols, t| t if symbols&.include?(symbol) } }
      closure(targets + @starts).to_a.sort.freeze
    end

    def build_automaton
      @edges = []
      @rules = rules.map do |name, left, brk, right|
        start, accept = compile(left)
        { name:, start:, accept:, break: brk, right: right.to_set }
      end
      @starts = @rules.map { it[:start] }
      initial = move(closure(@starts).to_a, SOT)

      # The reachable sets, from the state after `sot`.
      ids = { initial => 0 }
      sets = [initial]
      delta = []
      i = 0
      while i < sets.size
        delta[i] = @classes.each_index.map do |c|
          target = move(sets[i], c)
          ids[target] ||= (sets << target).size - 1
        end
        i += 1
      end
      decisions = sets.map { |states| @classes.each_index.map { |c| decide(states, c) } }

      # Moore's minimization: the states are split by their decisions, and
      # then by the blocks of their targets, until no block splits.
      block = decisions.map { decisions.uniq.index(it) }
      loop do
        signature = sets.each_index.map { |s| [block[s], delta[s].map { block[it] }] }
        refined = signature.map { signature.uniq.index(it) }
        break if refined.uniq.size == block.uniq.size

        block = refined
      end
      # Renumber the blocks by the first state of each (the state after `sot` is 0).
      numbers = {}
      sets.each_index { |s| numbers[block[s]] ||= numbers.size }
      count = numbers.size
      raise "too many states: #{count}" if count > 127

      @states = (0...count).to_a
      @transitions = Array.new(count)
      sets.each_index do |s|
        n = numbers[block[s]]
        @transitions[n] ||= @classes.each_index.map { |c| [decisions[s][c], numbers[block[delta[s][c]]]] }
      end
      # A shortest text that leads to each state (for the comments).
      @state_examples = { 0 => [] }
      queue = [0]
      until queue.empty?
        s = queue.shift
        @transitions[s].each_with_index do |(_, t), c|
          next if @state_examples.key?(t)

          @state_examples[t] = [*@state_examples[s], c]
          queue << t
        end
      end
      # A class after which the state does not depend on the text before it.
      @sync_states = @classes.each_index.map do |c|
        targets = @transitions.map { it[c][1] }.uniq
        targets.size == 1 ? targets[0] : nil
      end
    end

    # Whether the position between the text of `states` and a character of the
    # class `c` is a boundary: the first rule whose left side matches and
    # whose right side has `c`.
    def decide(states, c)
      rule = @rules.find { |r| states.include?(r[:accept]) && r[:right].include?(c) }
      raise "no rule decides #{@classes[c].name}" unless rule

      rule[:break]
    end
  end
end

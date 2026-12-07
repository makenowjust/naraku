# frozen_string_literal: true

require_relative '../generated_files'
require_relative '../../tools/lib/engine_insns'

module Generators
  # The generator of the instructions of the virtual machine of the matching
  # (src/engine/generated/insns.h) from tools/lib/engine_insns.rb: the
  # opcodes, the kinds of the operands, the slots of the operands by their
  # names, and the list of the instructions as an X macro.
  module EngineInsnsHeader
    NOTICE = GeneratedFiles.notice(__FILE__)

    module_function

    def generate(out)
      out.puts "// #{NOTICE}"
      out.puts '// The instructions of the virtual machine of the matching (tools/lib/engine_insns.rb).'
      out.puts
      out.puts '#ifndef NARAKU_ENGINE_GENERATED_INSNS_H'
      out.puts '#define NARAKU_ENGINE_GENERATED_INSNS_H'
      out.puts
      out.puts '// The kinds of the operands.'
      out.puts 'typedef enum {'
      out.puts '  INK_OPERAND_NONE = 0,'
      EngineInsns::OPERAND_KINDS.each do |kind, doc|
        out.puts c_comment("#{doc.sub(/\A./, &:upcase)}.", '  ')
        out.puts "  INK_OPERAND_#{kind.upcase},"
      end
      out.puts '} ink_operand_kind_t;'
      out.puts
      out.puts '// The kinds of the operands: X(NAME, name).'
      out.puts '#define INK_OPERAND_KINDS(X) \\'
      EngineInsns::OPERAND_KINDS.each_key.with_index do |kind, i|
        out.puts "  X(#{kind.upcase}, #{kind})#{' \\' if i < EngineInsns::OPERAND_KINDS.size - 1}"
      end
      out.puts
      out.puts '// The opcodes.'
      out.puts 'typedef enum {'
      EngineInsns::INSNS.each_with_index do |insn, i|
        operands = insn.operands.map { |name, kind| "#{name} (#{kind})" }.join(', ')
        out.puts c_comment("#{macro_name(insn)}#{" #{operands}" unless operands.empty?}: #{insn.doc}", '  ')
        out.puts "  INK_OP_#{macro_name(insn)} = #{i},"
      end
      out.puts c_comment('The number of the opcodes of the instructions that a program has (those before).', '  ')
      out.puts "  INK_OP_COUNT = #{EngineInsns::PROGRAM_INSNS.size},"
      out.puts c_comment('The number of all the opcodes, with the internal instructions.', '  ')
      out.puts "  INK_OP_ALL_COUNT = #{EngineInsns::INSNS.size},"
      out.puts '} ink_opcode_t;'
      out.puts
      out.puts '// The slot of each operand of an instruction (`ink_insn_slot_t`), by its name.'
      EngineInsns::INSNS.each do |insn|
        insn.operands.each_key.zip(insn.slots) do |name, slot|
          out.puts "#define INK_ARG_#{macro_name(insn)}_#{name.upcase} INK_SLOT_#{slot.upcase}"
        end
      end
      out.puts
      out.puts '// The instructions: X(NAME, name, number of the operands, units, kinds of the three operands,'
      out.puts '// slots of the three operands).'
      out.puts '#define INK_INSNS(X) \\'
      EngineInsns::INSNS.each_with_index do |insn, i|
        kinds = insn.operands.values.map { "INK_OPERAND_#{it.upcase}" }
        kinds += ['INK_OPERAND_NONE'] * (EngineInsns::MAX_OPERANDS - kinds.size)
        slots = insn.slots.map { "INK_SLOT_#{it.upcase}" }
        slots += ['INK_SLOT_A'] * (EngineInsns::MAX_OPERANDS - slots.size)
        line = "  X(#{macro_name(insn)}, #{insn.name}, #{insn.operands.size}, #{insn.units}, #{kinds.join(', ')}, " \
               "#{slots.join(', ')})"
        out.puts "#{line}#{' \\' if i < EngineInsns::INSNS.size - 1}"
      end
      out.puts
      out.puts '#endif  // NARAKU_ENGINE_GENERATED_INSNS_H'
    end

    # `text` as the lines of a comment of C, within 72 columns after `indent`.
    def c_comment(text, indent = '')
      words = text.split
      lines = [+'']
      words.each do |word|
        if lines.last.empty?
          lines.last << word
        elsif lines.last.size + 1 + word.size > 72
          lines << word.dup
        else
          lines.last << ' ' << word
        end
      end
      lines.map { "#{indent}// #{it}" }.join("\n")
    end

    def macro_name(insn) = insn.name.to_s.upcase
  end
end

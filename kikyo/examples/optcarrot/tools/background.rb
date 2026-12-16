# frozen_string_literal: true

require 'prism'

# Evaluate the original lookup expressions against live banks. This avoids
# keeping a second copy of Ruby's identity-keyed invalidation lists in C.
class Background
  def initialize
    @tree = Prism.parse_file(Optcarrot::PPU.instance_method(:setup_lut).source_location.first).value
  end

  def original(name)
    @tree.breadth_first_search { |node| node.is_a?(Prism::DefNode) && node.name == name } or raise "missing PPU##{name}"
  end

  def lookups
    setup = original(:setup_lut).body.body
    { '@name_lut': 'u32', '@attr_lut': 'attribute' }.map do |table, type|
      assignment = setup.find { |node| node.is_a?(Prism::InstanceVariableWriteNode) && node.name == table }
      map = assignment.value
      map = map.receiver if map.name == :freeze
      raise "unexpected #{table} initializer" unless map.name == :map

      # Retain local calculations and the value being cached. Discard the
      # reverse index and the key used to intern identical attribute rows.
      body = map.block.body.body
      statements = body.grep(Prism::LocalVariableWriteNode).reject { it.name == :key }
      result = body.find { it.is_a?(Prism::IndexOrWriteNode) }&.value || body.last
      <<~CODE
        #: (u32 i) -> #{type}
        def #{table.to_s.delete_prefix('@')}(#{map.block.parameters.slice.delete('|')})
          #{[*statements, result].map(&:slice).join("\n  ")}
        end
      CODE
    end.join
  end

  def overlays
    reads = %i[fetch_name open_attr].map do |name|
      method = original(name)
      lookup = method.breadth_first_search { |node| node.is_a?(Prism::CallNode) && node.name == :[] }
      method.slice.sub(lookup.slice, "#{lookup.receiver.slice.delete_prefix('@')}(#{lookup.arguments.slice})")
    end
    [*reads, write].join("\n")
  end

  private

  def write
    method = original(:poke_2007) # rubocop:disable Naming/VariableNumber
    bank = method.breadth_first_search { it.is_a?(Prism::LocalVariableWriteNode) && it.name == :nmt_bank }
    body = method.slice
    updates = method.breadth_first_search { it.is_a?(Prism::MultiWriteNode) && it.value.slice.start_with?('@lut_update[') }
    raise 'missing cache updates' unless updates

    body.sub!(updates.slice, '')
    %w[name_lut_update attr_lut_update].each do |name|
      update = method.breadth_first_search { |n| n.is_a?(Prism::IfNode) && n.predicate.slice == name }
      raise "missing #{name} loop" unless update

      body.sub!(update.slice, '')
    end

    # Keep native writes visible to the Ruby cartridge and mirrored ports.
    substitutions = {
      '@chr_mem_writable' => 'Host.chr_mem_writable(@device)',
      bank.slice => "bank = #{bank.value.arguments.slice}\n          nmt_bank = @nmt_ref[bank]",
      'nmt_bank[nmt_idx] = data' => "\\&\n            Host.store_byte(Host.at(Host.nmt_ref(@device), bank), nmt_idx, data)",
      '@chr_mem[addr] = data' => "\\&\n          Host.store_byte(Host.chr_mem(@device), addr, data)",
    }
    substitutions.each { |from, to| raise "missing #{from}" unless body.sub!(from, to) }
    body.lines.reject { it.strip.empty? }.join
  end
end

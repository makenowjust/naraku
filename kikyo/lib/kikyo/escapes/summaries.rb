# frozen_string_literal: true

module Kikyo
  class Escapes
    # The summary of a function, and its classes at a call of it.
    module Summaries
      private

      def summarize(ports)
        index = {}.compare_by_identity
        parts = []
        dirty = []
        written = []
        view = []
        frozen = []
        number = lambda do |node|
          return nil if node.nil?

          node = node.find
          return index[node] if index.key?(node)

          index[node] = parts.size
          parts << nil
          dirty << node.dirty
          written << node.written
          view << node.view
          frozen << node.frozen
          parts[index[node]] = node.parts.transform_values { number.call(it) }
          index[node]
        end
        Summary.new(parts:, dirty:, written:, view:, frozen:, self_port: number.call(@self), params: ports.map { number.call(it) },
                    result: @results.map { number.call(it) }.uniq)
      end

      # A class that the callee reaches from two ports, or twice from one, unifies
      # the classes of the caller there.
      def call(ir, callee, receivers, args)
        values = args.map { value(it) }
        # C borrows arguments and can return a reference to one of them.
        return receivers + values.flatten if callee.external

        analysis = @analyses.fetch(callee)
        return [] unless analysis

        @arena_boundaries ||= analysis.arena_boundaries?
        summary = analysis.summary
        images = {}
        instantiate = lambda do |index, nodes|
          return if index.nil? || nodes.empty?

          if images.key?(index)
            images[index] = [unify_all(images[index] + nodes)]
          else
            images[index] = nodes
            summary.parts[index].each { |key, inner| instantiate.call(inner, part(nodes, key)) }
          end
        end
        instantiate.call(summary.self_port, receivers) if callee.instance?
        summary.params.zip(values) { |index, nodes| instantiate.call(index, nodes) }
        # The other classes are of objects that the callee makes, which it writes
        # before the caller has them.
        reached = images.keys
        result = summary.result.flat_map do |index|
          instantiate.call(index, [made(ir, index)]) unless images.key?(index)
          images[index]
        end
        images.each do |index, nodes|
          place(ir, nodes) if summary.dirty[index]
          write(ir, nodes, callee) if summary.written[index] && reached.include?(index)
          nodes.each do |node|
            node.find.view ||= summary.view[index]
            node.find.frozen ||= summary.frozen[index]
          end
        end
        result
      end
    end
  end
end

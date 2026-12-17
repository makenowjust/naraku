# frozen_string_literal: true

require_relative '../../rakelib/kikyo/project'

module TestSources
  C_MODULES = <<~RUBY
    # @kikyo c_header: naraku.h, c_prefix: nk
    module C
    end

    # @kikyo c_header: naraku/internal/compiler_runtime/runtime.h, c_prefix: ink
    module Internal
    end
  RUBY
end

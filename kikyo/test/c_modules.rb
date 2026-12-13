# frozen_string_literal: true

module TestSources
  C_MODULES = <<~RUBY
    # @rbs %a{kikyo:c_header: naraku.h, c_prefix: nk}
    module C
    end

    # @rbs %a{kikyo:c_header: naraku/internal/compiler_runtime.h, c_prefix: ink}
    module Internal
    end
  RUBY
end

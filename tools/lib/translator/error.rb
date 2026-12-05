# frozen_string_literal: true

module Translator
  # A construction out of the subset, or a type error: the message names the
  # file and the line (`path:line: message`).
  class Error < StandardError
    attr_reader :path, :line

    def initialize(path, line, message)
      @path = path
      @line = line
      super("#{path}:#{line}: #{message}")
    end

    # An error at a node of Prism (or anything with a `location`) of `path`.
    def self.at(path, node, message) = new(path, node.location.start_line, message)
  end
end

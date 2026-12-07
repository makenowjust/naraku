# frozen_string_literal: true

module Kikyo
  class Error < StandardError
    attr_reader :path, :line

    def initialize(path, line, message)
      @path = path
      @line = line
      super("#{path}:#{line}: #{message}")
    end

    def self.at(path, node, message) = new(path, node.location.start_line, message)
  end
end

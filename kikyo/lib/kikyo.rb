# frozen_string_literal: true

require_relative 'kikyo/project'

module Kikyo
  def self.translate(paths, sources: {}, project: Project.new(prefix: 'kikyo')) = project.translate(paths, sources:)
end

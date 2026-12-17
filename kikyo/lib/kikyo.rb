# frozen_string_literal: true

require_relative 'kikyo/project'
require_relative 'kikyo/c_code/object_graph'

module Kikyo
  def self.check(paths, sources: {}, project: Project.new(prefix: 'kikyo')) = project.check(paths, sources:)
  def self.translate(paths, sources: {}, project: Project.new(prefix: 'kikyo')) = project.translate(paths, sources:)
end

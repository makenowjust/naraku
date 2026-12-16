# frozen_string_literal: true

require 'fileutils'
require_relative '../../lib/kikyo'

source = File.join(__dir__, 'kernels.rb')
project = Kikyo::Project.new(root: 'Kernels', prefix: 'oc')
translation = project.compile([source])
dir = File.expand_path('../../../build/optcarrot', __dir__)
FileUtils.mkdir_p(dir)
Dir.chdir(dir) do
  File.write('kernels.h', translation.header('kernels.h'))
  File.write('kernels.c', translation.source(source, header: 'kernels.h'))
  File.open('bindings.h', 'w') do |out|
    translation.cext_bindings(out, register: 'register_kernels', results: { 'oc_pixels_t' => 'pixels_to_ruby' })
  end

  File.write('optcarrot_native.c', <<~C)
    #include <ruby.h>
    #include "kernels.h"

    static VALUE pixels_to_ruby(oc_pixels_t p) {
      VALUE row[] = {
        INT2FIX(p.p0), INT2FIX(p.p1), INT2FIX(p.p2), INT2FIX(p.p3),
        INT2FIX(p.p4), INT2FIX(p.p5), INT2FIX(p.p6), INT2FIX(p.p7)
      };
      return rb_obj_freeze(rb_ary_new_from_values(8, row));
    }

    #include "bindings.h"

    void Init_optcarrot_native(void) {
      register_kernels(rb_define_module("Kernels"));
    }
  C
  system(RbConfig.ruby, '-rmkmf', '-e', 'create_makefile("optcarrot_native")', exception: true)
  system('make', exception: true)
end

# frozen_string_literal: true

module Optcarrot
  # @kikyo c_header: drivers.h, c_prefix: driver
  module Drivers
  end

  class Config
    attr_reader :print_fps_history #: bool
    attr_reader :print_p95fps #: bool

    # The entry point logs after the native frame completes.
    #: () -> u32
    def loglevel = 0
  end

  # Each port already has access to its machine and its output buffers.
  class Input
    # @rbs @port: Drivers::Port

    #: (u64 frame, Pads _pads) -> void
    def tick(frame, _pads) = Drivers.input(@port, frame)
  end

  class Video
    # @rbs @port: Drivers::Port

    #: (BoundedArray[i32] _pixels) -> Drivers::Fps?
    def tick(_pixels) = Drivers.video(@port)
  end

  class History
    #: (Drivers::Fps? fps) -> void
    def <<(fps)
      Drivers.record(fps) if fps
    end
  end

  class Audio
    # @rbs @port: Drivers::Port

    #: (BoundedArray[i32] _samples) -> void
    def tick(_samples) = Drivers.audio(@port)
  end
end

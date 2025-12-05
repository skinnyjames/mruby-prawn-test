# frozen_string_literal: true

module Prawn
  class Document
    # This module exposes a few low-level PDF features for those who want
    # to extend Prawn's core functionality.  If you are not comfortable with
    # low level PDF functionality as defined by Adobe's specification, chances
    # are you won't need anything you find here.
    #
    # @private
    module Internals
      def graphic_state
        renderer.graphic_state
      end

      def on_page_create
        renderer.on_page_create
      end

      # Save current graphics state.
      #
      # @yield Restores graphic state after the block.
      # @return [void]
      def save_graphics_state(state = nil, &block)
        save_transformation_stack
        renderer.save_graphics_state(state, &block)
        restore_transformation_stack if block
      end

      # Restore graphic state.
      #
      # @return [void]
      def restore_graphics_state
        restore_transformation_stack
        renderer.restore_graphics_state
      end

      # @devnote
      #   FIXME: This is a circular reference, because in theory Prawn should be
      #   passing instances of renderer to PDF::Core::Page, but it's passing
      #   Prawn::Document objects instead.
      #
      # A proper design would probably not require Prawn to directly instantiate
      # PDF::Core::Page objects at all!
      def compression_enabled?
        renderer.compression_enabled?
      end

      # @devnote
      #   FIXME: More circular references in PDF::Core::Page.
      def ref(data)
        renderer.ref(data)
      end

      def ref!(data)
        renderer.ref!(data)
      end

      def deref(data)
        renderer.deref(data)
      end 
  

      # @devnote
      #   FIXME: Another circular reference, because we mix in a module from
      #   PDF::Core to provide destinations, which in theory should not rely on
      #   a Prawn::Document object but is currently wired up that way.

      def names
        renderer.names
      end

      # @devnote
      #   FIXME: Circular reference because we mix PDF::Core::Text into
      #   Prawn::Document. PDF::Core::Text should either be split up or moved in
      #   its entirety back up into Prawn.
      def add_content(*args)
        renderer.add_content(*args)
      end

      # Document renderer.
      #
      # @return [PDF::Core::Renderer]
      def renderer
        @renderer ||= PDF::Core::Renderer.new(state)
      end
    end
  end
end

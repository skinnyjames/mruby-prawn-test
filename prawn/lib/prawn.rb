# frozen_string_literal: true
require_relative "./mruby-ext"
require_relative "../ttfunk/lib/ttfunk"
require_relative "../pdf-core/lib/pdf/core"
# Welcome to Prawn, the best PDF Generation library ever.
# This documentation covers user level functionality.
module Prawn
end

require_relative 'prawn/version'

require_relative 'prawn/errors'
require_relative "prawn/fonts"

require_relative 'prawn/image_handler'
require_relative 'prawn/utilities'
require_relative 'prawn/text'
require_relative 'prawn/graphics'
require_relative 'prawn/images'
require_relative 'prawn/images/image'
require_relative 'prawn/images/jpg'
require_relative 'prawn/images/png'
require_relative 'prawn/stamp'
require_relative 'prawn/soft_mask'
require_relative 'prawn/security'
require_relative 'prawn/transformation_stack'
require_relative 'prawn/document'
require_relative 'prawn/font'
require_relative 'prawn/measurements'
require_relative 'prawn/repeater'
require_relative 'prawn/outline'
require_relative 'prawn/grid'
require_relative 'prawn/view'

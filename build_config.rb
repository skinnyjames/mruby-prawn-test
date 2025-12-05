MRuby::Build.new do |conf|
  if ENV['VisualStudioVersion'] || ENV['VSINSTALLDIR']
    toolchain :visualcpp
  else
    toolchain :clang
  end

  conf.enable_debug
  conf.enable_test
  conf.gembox 'full-core'

  conf.gem __dir__

  # Generate mrbc command
  conf.gem :core => "mruby-bin-mrbc"
  conf.gem :core => "mruby-bin-mirb"
end
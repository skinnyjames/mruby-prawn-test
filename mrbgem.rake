# example gemspec
MRuby::Gem::Specification.new('mruby-prawn') do |spec|
  spec.license = 'MIT'
  spec.author  = 'Gregory Brown & Contributors'
  spec.summary = 'Fast, Nimble PDF Generation For MRuby'
  spec.version = '0.1.0'

  spec.add_dependency 'mruby-encoding'
  spec.add_dependency 'mruby-zlib', github: 'jbreeden/mruby-zlib'
  spec.add_dependency 'mruby-stringio', github: 'ksss/mruby-stringio'
  spec.add_dependency 'mruby-sha1', github: 'mattn/mruby-sha1'
  spec.add_dependency 'mruby-regexp-pcre'
  spec.add_dependency 'mruby-bin-theorem'
  # spec.add_dependency 'mruby-metaprog'
  # spec.add_dependency 'mruby-file-stat'
  # spec.add_dependency 'mruby-dir'
  # spec.add_dependency 'mruby-dir-glob'
end
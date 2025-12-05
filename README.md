
# POC for building PrawnPDF with MRuby

1. `ruby setup.rb` will concatenate the prawn project into `mrblib`, compile mruby and create the following output
  * `tmp/mruby/build/host/lib/libmruby.a` compile against this to include prawn
  * `tmp/mruby/build/host/bin/mirb` interactive ruby with prawn included
  * `tmp/mruby/build/host/bin/theorem` for running tests in test/
2. `./test.sh` to run tests

# To add C functionality

`src/mrb_prawn.c` has hooks for init and finalize, c code can be added here.
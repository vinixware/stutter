@[has_globals]
module main

import stutter

__global config = stutter.Config{
	name:      'demo'
	defaults:  'gap := 4'
	skip_file: true
}.read()

struct Settings {
	gap int
}

fn main() {
	settings := config.decode(Settings{}) or {
		eprintln(err)
		exit(1)
	}
	println(settings.gap)
}

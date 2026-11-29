module stutter

import os
import time
import vile.scheme

struct Settings {
mut:
	font      string = 'mono'
	gap       int    = 4
	enabled   bool
	threshold f64
	names     []string
}

fn test_evaluation_and_struct_decoding() {
	r := Config{ name: 'demo' }.parse('double(n) := n * 2\ngap := double(7)\nenabled := #t\nthreshold := 0.5\nnames := ["a", "b"]')!
	settings := r.decode(Settings{})!
	assert settings.font == 'mono'
	assert settings.gap == 14
	assert settings.enabled && settings.threshold == 0.5
	assert settings.names == ['a', 'b']
	assert r.value('double')!.kind() == .procedure
	assert Config{ name: 'demo' }.parse('')!.decode(Settings{})!.gap == 4
	for source in ['gap := "bad"', 'gap := 2147483648', 'enabled := 1', 'font := 1', 'font := "a\0b"'] {
		r2 := Config{ name: 'demo' }.parse(source)!
		if _ := r2.decode(Settings{}) {
			assert false, source
		}
	}
	assert r.decode(Settings{ gap: 9, font: 'custom' })!.font == 'custom'
}

struct MultiwordSettings {
	border_width int = 1
}

fn test_hyphenated_and_underscored_bindings() {
	assert Config{ name: 'demo' }.parse('border-width := 3')!.decode(MultiwordSettings{})!.border_width == 3
	assert Config{ name: 'demo' }.parse('border_width := 2')!.decode(MultiwordSettings{})!.border_width == 2
	assert Config{ name: 'demo' }.parse('border_width := 2\nborder-width := 3')!.decode(MultiwordSettings{})!.border_width == 3
}

fn test_file_discovery_defaults_and_relative_loads() {
	dir := os.join_path(os.temp_dir(), 'stutter-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir_all(os.join_path(dir, 'demo'))!
	previous := os.getenv_opt('XDG_CONFIG_HOME')
	defer {
		if value := previous {
			os.setenv('XDG_CONFIG_HOME', value, true)
		} else {
			os.unsetenv('XDG_CONFIG_HOME')
		}
		os.rmdir_all(dir) or { panic(err) }
	}
	os.setenv('XDG_CONFIG_HOME', dir, true)
	path := os.join_path(dir, 'demo', 'config.vile')
	assert config_path('demo') == path
	base := 'step := 3\ngap := step\nfont := "default"'
	assert Config{ name: 'demo', defaults: base }.read_checked()!.decode(Settings{})!.gap == 3
	os.write_file(os.join_path(dir, 'demo', 'palette.scm'), '(define accent "user")')!
	os.write_file(path, 'load("./palette.scm")\nfont := accent')!
	fallback := Config{ name: 'demo', defaults: base }.read_checked()!.decode(Settings{})!
	assert fallback.font == 'user' && fallback.gap == 4
	overlay := Config{ name: 'demo', defaults: base, defaults_mode: .overlay, evals: ['gap := step + 5'] }.read_checked()!.decode(Settings{})!
	assert overlay.font == 'user' && overlay.gap == 8
	assert Config{ name: 'demo', defaults: base, skip_file: true }.read_checked()!.decode(Settings{})!.font == 'default'
	assert Config{ name: 'demo', default_path: path }.read_checked()!.decode(Settings{})!.font == 'user'
	for spec in [Config{ name: 'demo', path: os.join_path(dir, 'missing') },
		Config{ name: 'other', required: true }] {
		if _ := spec.read_checked() {
			assert false
		}
	}
	// Malformed or unreadable present files must never fall back to defaults.
	os.write_file(path, 'gap := (')!
	if _ := (Config{ name: 'demo', defaults: base }).read_checked() {
		assert false
	}
	if _ := (Config{ name: 'demo', path: dir, defaults: base }).read_checked() {
		assert false
	}
	os.write_file(path, 'gap := 9')!
	assert Config{ name: 'demo' }.read_checked()!.decode(Settings{})!.gap == 9
}

fn test_errors_labels_and_step_limit() {
	for source in ['gap :=', 'gap := (', 'missing(1)'] {
		if _ := (Config{ name: 'demo' }).parse(source) {
			assert false, source
		} else {
			assert err.msg().contains('<demo config>'), err.msg()
		}
	}
	if _ := (Config{ name: 'demo', max_steps: 100 }).parse('forever() := forever()\nforever()') {
		assert false
	}
	if _ := (Config{ name: 'demo', max_steps: -1 }).reader() {
		assert false
	}
	mut r := Config{ name: 'demo', max_steps: 0 }.parse('count(n) := if(n == 0, 42, count(n - 1))')!
	assert r.eval('count(200)', '<unlimited>')!.as_integer()! == 42
}

fn test_deferred_callbacks_and_error_recovery() {
	mut r := Config{ name: 'demo' }.parse('count := 0\nadd := fn() { count = count + 2 }\ncurrent := fn() { count }\nbroken := fn() { missing }')!
	assert r.call(r.value('current')!)!.as_integer()! == 0
	r.call(r.value('add')!)!
	if _ := r.call(r.value('broken')!) {
		assert false
	}
	assert r.call(r.value('current')!)!.as_integer()! == 2
	// Calls do not create a temporary global or lose captured locals.
	mut other := Config{ name: 'demo' }.parse('make(n) := fn() { n = n + 1, n }\nnext := make(5)')!
	assert other.call(other.value('next')!)!.as_integer()! == 6
	assert other.call(other.value('next')!)!.as_integer()! == 7
	assert r.call(r.value('current')!)!.as_integer()! == 2
	mut settings := Config{ name: 'demo' }.parse('gap := 4\nbump := fn() { gap = gap + 1 }')!
	settings.call(settings.value('bump')!)!
	assert settings.decode(Settings{})!.gap == 5
}

fn test_aliases_preserve_data_and_loaded_files() {
	dir := os.join_path(os.temp_dir(), 'stutter-alias-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir(dir)!
	defer { os.rmdir_all(dir) or { panic(err) } }
	os.write_file(os.join_path(dir, 'clock.vile'), 'clock("included")')!
	path := os.join_path(dir, 'config.vile')
	os.write_file(path, 'load("./clock.vile")\ndata := \'(clock, bad, 0)\ngap := 9')!
	c := Config{
		name:       'demo'
		path:       path
		aliases:    {
			'clock': 'set-font'
		}
		primitives: {
			'set-font': fn (mut vm scheme.VM, args []scheme.Value) !scheme.Value {
				scheme.check_arity('set-font', args.len, 1, 1)!
				vm.define('font', scheme.string_value(str_of(args[0], 'font')!))!
				return scheme.unspecified()
			}
		}
	}
	assert c.read_checked()!.decode(Settings{})!.font == 'included'
	mut r := c.parse('quoted := \'(clock, bad, 0)\nexplicit := quote((clock, bad, 0))\nquasi := `(clock, bad, 0)\nclock("λ")')!
	assert r.decode(Settings{})!.font == 'λ'
	assert r.eval('car(quoted)', '<test>')!.symbol_name()! == 'clock'
	assert r.eval('car(explicit)', '<test>')!.symbol_name()! == 'clock'
	assert r.eval('car(quasi)', '<test>')!.symbol_name()! == 'clock'
	assert r.eval('; clock()\n"clock"', '<test>')!.as_string()! == 'clock'
}

fn test_pairs_and_conversions() {
	mut r := Config{ name: 'demo' }.parse('words := ["one", "two"]\nbig := 2147483648\nfraction := 1/2\ninteger := 3\ntext := ""\nempty := \'()\nbad := [1]')!
	assert strs_of(r.value('words')!, 'words')! == ['one', 'two']
	assert strs_of(r.value('empty')!, 'empty')!.len == 0
	assert strs_of(r.eval('list("one", "two")', '<list>')!, 'words')! == ['one', 'two']
	assert ratio_of(r.value('fraction')!, 'ratio')! == 0.5
	assert float_of(r.value('integer')!, 'integer')! == 3.0
	assert count_of(r.value('integer')!, 'count', 2)! == 3
	if _ := int_of(r.value('big')!, 'big') {
		assert false
	}
	if _ := strs_of(r.value('bad')!, 'words') {
		assert false
	}
	if _ := string_option(r.value('text')!, 'text', false) {
		assert false
	}
	assert string_option(r.value('text')!, 'text', true)! == ''
	assert dir_path('root', '/tmp')! == '/tmp/'
	assert dir_path('root', '/')! == '/'
	if _ := dir_path('root', '') {
		assert false
	}
	r.machine.register('settings', fn (mut _vm scheme.VM, args []scheme.Value) !scheme.Value {
		pairs(args, ['font', 'gap'])!
		return scheme.unspecified()
	})!
	for source in ["settings('gap, 1, 'gap, 2)", "settings('other, 1)", "settings('gap)",
		'settings("gap", 1)'] {
		if _ := r.eval(source, '<pairs>') {
			assert false, source
		}
	}
}

fn test_native_forms_and_ordered_options() {
	mut settings := &Settings{}
	c := Config{
		name:       'demo'
		primitives: {
			'custom': fn [mut settings] (mut vm scheme.VM, args []scheme.Value) !scheme.Value {
				names := apply_options(mut settings, args, ['font', 'gap', 'enabled', 'threshold',
					'names'], ['font'])!
				assert names == ['gap', 'gap', 'font']
				assert vm.eval('(+ 20 22)')!.as_integer()! == 42
				return scheme.unspecified()
			}
		}
	}
	c.parse('custom(\'gap, 2, \'gap, 7, \'font, "native")')!
	assert settings.gap == 7 && settings.font == 'native'
	if _ := apply_options(mut settings, [scheme.symbol('font')!, scheme.string_value('')], ['font'], ['font']) {
		assert false
	}
	if _ := apply_options(mut settings, [scheme.symbol('unknown')!, scheme.integer(1)], ['gap'], []string{}) {
		assert false
	}
	mut r := Config{
		name:       'demo'
		primitives: {
			'repo': fn (mut _vm scheme.VM, args []scheme.Value) !scheme.Value {
				scheme.check_arity('repo', args.len, 2, 2)!
				return scheme.list([scheme.string_value(str_of(args[0], 'name')!),
					scheme.string_value(str_of(args[1], 'url')!)])
			}
		}
	}.parse('repositories := [repo("core", "https://example.org/core")]')!
	assert r.value('repositories')!.vector_items()![0].list_items()![0].as_string()! == 'core'
}

fn test_scheme_mode_and_default_hooks() {
	mut called := &[]bool{}
	c := Config{
		name:           'demo'
		syntax:         .scheme
		skip_file:      true
		defaults:       '(define step 3) (define gap step)'
		evals:          ['(define gap (+ step 2))']
		after_defaults: fn [mut called] () { called << true }
	}
	assert c.read_checked()!.decode(Settings{})!.gap == 5
	assert called.len == 1
	assert c.parse('(define gap 8) (define enabled #t)')!.decode(Settings{})!.gap == 8
	assert called.len == 1 // parse never evaluates defaults or hooks.
}

fn test_default_ports_and_file_callback_source() {
	mut r := Config{ name: 'demo' }.reader()!
	assert r.eval('eof-object?(read-char())', '<ports>')!.as_boolean()!
	r.eval('display("quiet")\nwrite(42)\nnewline()', '<ports>')!
	assert r.eval('char-ready?()', '<ports>')!.as_boolean()!
	dir := os.join_path(os.temp_dir(), 'stutter-source-${os.getpid()}-${time.sys_mono_now()}')
	os.mkdir(dir)!
	defer { os.rmdir_all(dir) or { panic(err) } }
	path := os.join_path(dir, 'config.scm')
	os.write_file(path, '(define callback (lambda () (load "./later.vile")))')!
	os.write_file(os.join_path(dir, 'later.vile'), 'gap := 17')!
	mut from_file := Config{ name: 'demo', path: path }.read_checked()!
	from_file.call(from_file.value('callback')!)!
	assert from_file.decode(Settings{})!.gap == 17
}

module stutter

import vile.scheme

// bool_of requires a Vile boolean.
pub fn bool_of(v scheme.Value, what string) !bool {
	if v.kind() != .boolean { return error('config: ${what} must be #t or #f') }
	return v.as_boolean()!
}

// str_of requires a quoted string.
pub fn str_of(v scheme.Value, what string) !string {
	if v.kind() != .string { return error('config: ${what} must be a quoted string') }
	return v.as_string()!
}

// strs_of accepts a string, vector, or proper list.
pub fn strs_of(v scheme.Value, what string) ![]string {
	mut result := []string{}
	match v.kind() {
		.nil {}
		.string { result << v.as_string()! }
		.pair {
			for item in v.list_items()! { result << str_of(item, what)! }
		}
		.vector {
			for item in v.vector_items()! { result << str_of(item, what)! }
		}
		else { return error('config: ${what} must be a string, vector, or list of strings') }
	}
	return result
}

// int_of requires an integer representable by V's int type.
pub fn int_of(v scheme.Value, what string) !int {
	if v.kind() != .integer { return error('config: ${what} must be an integer') }
	n := v.as_integer()!
	if n < -2147483648 || n > 2147483647 {
		return error('config: ${what} integer is too large')
	}
	return int(n)
}

// float_of accepts a Vile integer, rational, or real.
pub fn float_of(v scheme.Value, what string) !f64 {
	return match v.kind() {
		.real, .rational { v.as_real()! }
		.integer { f64(v.as_integer()!) }
		else { error('config: ${what} must be a number') }
	}
}

// ratio_of requires a finite number between zero and one.
pub fn ratio_of(v scheme.Value, what string) !f64 {
	f := float_of(v, what)!
	if !(f >= 0.0 && f <= 1.0) { return error('config: ${what} must be between 0 and 1') }
	return f
}

// count_of requires a V int no smaller than low.
pub fn count_of(v scheme.Value, what string, low int) !int {
	n := int_of(v, what)!
	if n < low { return error('config: ${what} must be at least ${low}') }
	return n
}

// dir_path requires a nonempty directory name and adds a trailing slash.
pub fn dir_path(what string, value string) !string {
	if value == '' { return error('config: ${what} must not be empty') }
	return if value.ends_with('/') { value } else { value + '/' }
}

// cell_of accepts one Unicode character, optionally allowing an empty string.
pub fn cell_of(v scheme.Value, what string, may_be_empty bool) !string {
	text := str_of(v, what)!
	if text.runes().len != 1 && !(may_be_empty && text == '') {
		return error('config: ${what} must be one character')
	}
	return text
}

// string_option rejects NUL bytes and, unless allowed, empty strings.
pub fn string_option(v scheme.Value, key string, allow_empty bool) !string {
	text := str_of(v, '${key}')!
	if text.contains('\x00') || (!allow_empty && text == '') {
		return error('${key} expects a nonempty string without NUL')
	}
	return text
}

// int_option requires an integer within an inclusive range.
pub fn int_option(v scheme.Value, key string, low int, high int) !int {
	if v.kind() != .integer || v.as_integer()! < low || v.as_integer()! > high {
		return error('${key} expects an integer from ${low} to ${high}')
	}
	return int(v.as_integer()!)
}

// keyword_args reads quoted symbol/value pairs, preserving order and repeated
// names for application-specific native procedures.
pub fn keyword_args(form string, args []scheme.Value) !([]string, []scheme.Value) {
	if args.len % 2 != 0 { return error('config: ${form} keys and values come in pairs') }
	mut keys := []string{}
	mut values := []scheme.Value{}
	for i := 0; i < args.len; i += 2 {
		if args[i].kind() != .symbol {
			return error('config: ${form} expected a quoted option name')
		}
		keys << args[i].symbol_name()!
		values << args[i + 1]
	}
	return keys, values
}

// pairs validates an option set and rejects duplicates. An empty allowed list
// accepts any key; applications can then validate using apply_values.
pub fn pairs(args []scheme.Value, allowed []string) !map[string]scheme.Value {
	keys, values := keyword_args('options', args)!
	mut result := map[string]scheme.Value{}
	for i, key in keys {
		if allowed.len > 0 && key !in allowed { return error('unknown option ${key}') }
		if key in result { return error('duplicate option ${key}') }
		result[key] = values[i]
	}
	return result
}

// apply_options maps option names to fields, allowing repeated settings. It returns the field names explicitly set by this call.
pub fn apply_options[T](mut target T, args []scheme.Value, allowed []string, nonempty []string) ![]string {
	keys, values := keyword_args('options', args)!
	mut specified := []string{}
	for i, key in keys {
		field := key.replace('-', '_')
		if field !in allowed { return error('unknown setting ${key}') }
		apply_values(mut target, {
			field: values[i]
		}, nonempty)!
		specified << field
	}
	return specified
}

// apply_values checks and assigns a map of options to the target's fields.
pub fn apply_values[T](mut target T, values map[string]scheme.Value, nonempty []string) ! {
	for key, value in values {
		name := key.replace('-', '_')
		mut found := false
		$for field in T.fields {
			if field.name == name {
				found = true
				$if field.typ is string {
					target.$(field.name) = string_option(value, key, name !in nonempty)!
				} $else $if field.typ is bool {
					target.$(field.name) = bool_of(value, '${key}')!
				} $else $if field.typ is int {
					target.$(field.name) = int_of(value, '${key}')!
				} $else $if field.typ is f64 {
					target.$(field.name) = float_of(value, '${key}')!
				} $else $if field.typ is []string {
					target.$(field.name) = strs_of(value, '${key}')!
				} $else {
					return error('unsupported config field ${name}')
				}
			}
		}
		if !found { return error('unknown setting ${key}') }
	}
}

package schema_macros

// Clean, zero-allocation lightweight regex validator + matcher for compile-time
// #schema.pattern("..."), #schema.email, and #schema.uuidV4 validation.
// Supports: ^ $ . [a-z0-9-] [^...] \d \D \w \W \s \S * + ? {m} {m,} {m,n} (...) |

is_ascii_digit :: proc(b: u8) -> bool {
	return b >= '0' && b <= '9'
}

is_ascii_word :: proc(b: u8) -> bool {
	return (b >= '0' && b <= '9') || (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || b == '_'
}

is_ascii_space :: proc(b: u8) -> bool {
	return b == ' ' || b == '\t' || b == '\n' || b == '\r' || b == '\f'
}

is_ascii_hex :: proc(b: u8) -> bool {
	return (b >= '0' && b <= '9') || (b >= 'A' && b <= 'F') || (b >= 'a' && b <= 'f')
}

is_valid_email :: proc(s: string) -> bool {
	n := len(s)
	if n < 3 || n > 254 {
		return false
	}
	at_pos := -1
	for i := 0; i < n; i += 1 {
		c := s[i]
		if c <= 32 || c >= 127 {
			return false
		}
		if c == '@' {
			if at_pos >= 0 {
				return false
			}
			at_pos = i
		}
	}
	if at_pos <= 0 || at_pos >= n - 3 {
		return false
	}
	if s[0] == '.' || s[at_pos - 1] == '.' {
		return false
	}
	dom_start := at_pos + 1
	if s[dom_start] == '.' || s[n - 1] == '.' {
		return false
	}
	has_dot := false
	last_dot := -1
	for j := dom_start; j < n; j += 1 {
		c := s[j]
		if c == '.' {
			if j > dom_start && s[j - 1] == '.' {
				return false
			}
			has_dot = true
			last_dot = j
		} else if !(is_ascii_word(c) || c == '-') {
			return false
		}
	}
	return has_dot && (n - last_dot - 1) >= 2
}

is_valid_uuid_v4 :: proc(s: string) -> bool {
	if len(s) != 36 {
		return false
	}
	for i := 0; i < 36; i += 1 {
		c := s[i]
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if c != '-' {
				return false
			}
		} else if i == 14 {
			if c != '4' {
				return false
			}
		} else if i == 19 {
			if !(c == '8' || c == '9' || c == 'a' || c == 'b' || c == 'A' || c == 'B') {
				return false
			}
		} else if !is_ascii_hex(c) {
			return false
		}
	}
	return true
}

validate_regex_syntax :: proc(pat: string) -> (ok: bool, msg: string) {
	n := len(pat)
	paren_depth := 0
	in_class := false
	class_start := 0
	prev_quantifiable := false
	i := 0
	for i < n {
		c := pat[i]
		if in_class {
			if c == '\\' {
				if i + 1 >= n {
					return false, "trailing backslash inside character class"
				}
				i += 2
				continue
			}
			if c == ']' && i > class_start {
				in_class = false
				prev_quantifiable = true
				i += 1
				continue
			}
			if i + 2 < n && pat[i + 1] == '-' && pat[i + 2] != ']' {
				lo := c
				hi := pat[i + 2]
				if hi != '\\' && lo > hi {
					return false, "inverted character range in character class"
				}
				i += 3
				continue
			}
			i += 1
			continue
		}
		if c == '\\' {
			if i + 1 >= n {
				return false, "trailing backslash in regex pattern"
			}
			prev_quantifiable = true
			i += 2
			continue
		}
		if c == '[' {
			in_class = true
			i += 1
			if i < n && pat[i] == '^' {
				i += 1
			}
			class_start = i
			if i < n && pat[i] == ']' {
				i += 1
			}
			continue
		}
		if c == '(' {
			paren_depth += 1
			prev_quantifiable = false
			i += 1
			continue
		}
		if c == ')' {
			if paren_depth == 0 {
				return false, "unmatched closing ')' in regex pattern"
			}
			paren_depth -= 1
			prev_quantifiable = true
			i += 1
			continue
		}
		if c == '|' || c == '^' || c == '$' {
			prev_quantifiable = false
			i += 1
			continue
		}
		if c == '*' || c == '+' || c == '?' {
			if !prev_quantifiable {
				return false, "quantifier has nothing to repeat in regex pattern"
			}
			prev_quantifiable = false
			i += 1
			continue
		}
		if c == '{' {
			j := i + 1
			if j >= n || !is_ascii_digit(pat[j]) {
				return false, "malformed '{...}' quantifier in regex pattern"
			}
			min_v := 0
			for j < n && is_ascii_digit(pat[j]) {
				min_v = min_v * 10 + int(pat[j] - '0')
				j += 1
			}
			if j < n && pat[j] == '}' {
				if !prev_quantifiable {
					return false, "quantifier '{n}' has nothing to repeat"
				}
				prev_quantifiable = false
				i = j + 1
				continue
			}
			if j < n && pat[j] == ',' {
				j += 1
				if j < n && pat[j] == '}' {
					if !prev_quantifiable {
						return false, "quantifier '{n,}' has nothing to repeat"
					}
					prev_quantifiable = false
					i = j + 1
					continue
				}
				if j >= n || !is_ascii_digit(pat[j]) {
					return false, "malformed '{min,max}' quantifier in regex pattern"
				}
				max_v := 0
				for j < n && is_ascii_digit(pat[j]) {
					max_v = max_v * 10 + int(pat[j] - '0')
					j += 1
				}
				if j >= n || pat[j] != '}' {
					return false, "unclosed '{min,max}' quantifier in regex pattern"
				}
				if max_v < min_v {
					return false, "quantifier max < min in '{min,max}'"
				}
				if !prev_quantifiable {
					return false, "quantifier '{min,max}' has nothing to repeat"
				}
				prev_quantifiable = false
				i = j + 1
				continue
			}
			return false, "unclosed '{...}' quantifier in regex pattern"
		}
		prev_quantifiable = true
		i += 1
	}
	if in_class {
		return false, "unclosed '[' character class in regex pattern"
	}
	if paren_depth != 0 {
		return false, "unclosed '(' group in regex pattern"
	}
	return true, ""
}

@(private = "file")
rx_match_escape :: proc(esc: u8, ch: u8) -> bool {
	switch esc {
	case 'd': return is_ascii_digit(ch)
	case 'D': return !is_ascii_digit(ch)
	case 'w': return is_ascii_word(ch)
	case 'W': return !is_ascii_word(ch)
	case 's': return is_ascii_space(ch)
	case 'S': return !is_ascii_space(ch)
	case 'n': return ch == '\n'
	case 'r': return ch == '\r'
	case 't': return ch == '\t'
	}
	return ch == esc
}

@(private = "file")
rx_find_class_end :: proc(pat: string, start: int, end_idx: int) -> int {
	i := start
	if i < end_idx && pat[i] == '^' {
		i += 1
	}
	if i < end_idx && pat[i] == ']' {
		i += 1
	}
	for i < end_idx {
		if pat[i] == '\\' {
			i += 2
		} else if pat[i] == ']' {
			return i
		} else {
			i += 1
		}
	}
	return -1
}

@(private = "file")
rx_match_class :: proc(pat: string, start: int, end_idx: int, ch: u8) -> bool {
	i := start
	neg := false
	if i < end_idx && pat[i] == '^' {
		neg = true
		i += 1
	}
	matched := false
	for i < end_idx {
		c := pat[i]
		if c == '\\' && i + 1 < end_idx {
			if rx_match_escape(pat[i + 1], ch) {
				matched = true
			}
			i += 2
		} else if i + 2 < end_idx && pat[i + 1] == '-' && pat[i + 2] != ']' {
			if ch >= c && ch <= pat[i + 2] {
				matched = true
			}
			i += 3
		} else {
			if ch == c {
				matched = true
			}
			i += 1
		}
	}
	return !matched if neg else matched
}

@(private = "file")
rx_find_group_end :: proc(pat: string, open_idx: int, end_idx: int) -> int {
	depth := 1
	i := open_idx + 1
	in_class := false
	for i < end_idx {
		c := pat[i]
		if c == '\\' {
			i += 2
		} else if in_class {
			if c == ']' {
				in_class = false
			}
			i += 1
		} else if c == '[' {
			in_class = true
			i += 1
		} else if c == '(' {
			depth += 1
			i += 1
		} else if c == ')' {
			depth -= 1
			if depth == 0 {
				return i
			}
			i += 1
		} else {
			i += 1
		}
	}
	return -1
}

@(private = "file")
rx_parse_quant :: proc(pat: string, q_pos: int, end_idx: int) -> (min_r: int, max_r: int, next_p: int) {
	if q_pos >= end_idx {
		return 1, 1, q_pos
	}
	c := pat[q_pos]
	if c == '*' {
		return 0, -1, q_pos + 1
	}
	if c == '+' {
		return 1, -1, q_pos + 1
	}
	if c == '?' {
		return 0, 1, q_pos + 1
	}
	if c == '{' {
		i := q_pos + 1
		if i >= end_idx || !is_ascii_digit(pat[i]) {
			return 1, 1, q_pos
		}
		min_v := 0
		for i < end_idx && is_ascii_digit(pat[i]) {
			min_v = min_v * 10 + int(pat[i] - '0')
			i += 1
		}
		if i < end_idx && pat[i] == '}' {
			return min_v, min_v, i + 1
		}
		if i < end_idx && pat[i] == ',' {
			i += 1
			if i < end_idx && pat[i] == '}' {
				return min_v, -1, i + 1
			}
			if i < end_idx && is_ascii_digit(pat[i]) {
				max_v := 0
				for i < end_idx && is_ascii_digit(pat[i]) {
					max_v = max_v * 10 + int(pat[i] - '0')
					i += 1
				}
				if i < end_idx && pat[i] == '}' {
					return min_v, max_v, i + 1
				}
			}
		}
	}
	return 1, 1, q_pos
}

@(private = "file")
rx_match_atom :: proc(pat: string, a_start: int, a_end: int, ch: u8) -> bool {
	c := pat[a_start]
	if c == '.' {
		return ch != '\n'
	}
	if c == '\\' && a_start + 1 < a_end {
		return rx_match_escape(pat[a_start + 1], ch)
	}
	if c == '[' {
		return rx_match_class(pat, a_start + 1, a_end - 1, ch)
	}
	return ch == c
}

@(private = "file")
rx_next_pipe :: proc(pat: string, p_start: int, p_end: int) -> int {
	depth := 0
	in_class := false
	i := p_start
	for i < p_end {
		c := pat[i]
		if c == '\\' {
			i += 2
		} else if in_class {
			if c == ']' {
				in_class = false
			}
			i += 1
		} else if c == '[' {
			in_class = true
			i += 1
		} else if c == '(' {
			depth += 1
			i += 1
		} else if c == ')' {
			depth -= 1
			i += 1
		} else if c == '|' && depth == 0 {
			return i
		} else {
			i += 1
		}
	}
	return -1
}

@(private = "file")
rx_match_branches_exact :: proc(
	pat: string,
	p_start, p_end: int,
	txt: string,
	t_pos, t_limit: int,
	steps: ^int,
) -> bool {
	cur := p_start
	for {
		pipe := rx_next_pipe(pat, cur, p_end)
		br_end := pipe if pipe >= 0 else p_end
		if rx_match_seq_exact(pat, cur, br_end, txt, t_pos, t_limit, steps) {
			return true
		}
		if pipe < 0 {
			break
		}
		cur = pipe + 1
	}
	return false
}

@(private = "file")
rx_match_group_exact :: proc(
	pat: string,
	g_start, g_end: int,
	min_r, max_r, count: int,
	txt: string,
	t_pos, t_limit: int,
	next_p, p_end: int,
	steps: ^int,
) -> bool {
	steps^ += 1
	if steps^ > 20000 {
		return false
	}
	if count >= min_r {
		if rx_match_seq_exact(pat, next_p, p_end, txt, t_pos, t_limit, steps) {
			return true
		}
	}
	if max_r >= 0 && count >= max_r {
		return false
	}
	for pos := t_pos; pos <= t_limit; pos += 1 {
		if pos == t_pos && count >= min_r {
			continue
		}
		if rx_match_branches_exact(pat, g_start, g_end, txt, t_pos, pos, steps) {
			if rx_match_group_exact(pat, g_start, g_end, min_r, max_r, count + 1, txt, pos, t_limit, next_p, p_end, steps) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
rx_match_seq_exact :: proc(
	pat: string,
	p_pos, p_end: int,
	txt: string,
	t_pos, t_limit: int,
	steps: ^int,
) -> bool {
	steps^ += 1
	if steps^ > 20000 {
		return false
	}
	if p_pos >= p_end {
		return t_pos == t_limit
	}
	c := pat[p_pos]
	if c == '^' {
		return t_pos == 0 && rx_match_seq_exact(pat, p_pos + 1, p_end, txt, t_pos, t_limit, steps)
	}
	if c == '$' {
		return t_pos == t_limit && rx_match_seq_exact(pat, p_pos + 1, p_end, txt, t_pos, t_limit, steps)
	}
	a_start := p_pos
	a_end := p_pos + 1
	is_group := false
	if c == '\\' && p_pos + 1 < p_end {
		a_end = p_pos + 2
	} else if c == '[' {
		ce := rx_find_class_end(pat, p_pos + 1, p_end)
		if ce < 0 {
			return false
		}
		a_end = ce + 1
	} else if c == '(' {
		ge := rx_find_group_end(pat, p_pos, p_end)
		if ge < 0 {
			return false
		}
		a_end = ge + 1
		is_group = true
	}
	min_r, max_r, next_p := rx_parse_quant(pat, a_end, p_end)
	if is_group {
		return rx_match_group_exact(pat, a_start + 1, a_end - 1, min_r, max_r, 0, txt, t_pos, t_limit, next_p, p_end, steps)
	}
	max_possible := 0
	for t_pos + max_possible < t_limit {
		if max_r >= 0 && max_possible >= max_r {
			break
		}
		if rx_match_atom(pat, a_start, a_end, txt[t_pos + max_possible]) {
			max_possible += 1
		} else {
			break
		}
	}
	for k := max_possible; k >= min_r; k -= 1 {
		if rx_match_seq_exact(pat, next_p, p_end, txt, t_pos + k, t_limit, steps) {
			return true
		}
	}
	return false
}

@(private = "file")
rx_match_branches :: proc(
	pat: string,
	p_start, p_end: int,
	txt: string,
	t_pos, t_len: int,
	steps: ^int,
) -> bool {
	cur := p_start
	for {
		pipe := rx_next_pipe(pat, cur, p_end)
		br_end := pipe if pipe >= 0 else p_end
		if rx_match_seq(pat, cur, br_end, txt, t_pos, t_len, steps) {
			return true
		}
		if pipe < 0 {
			break
		}
		cur = pipe + 1
	}
	return false
}

@(private = "file")
rx_match_group :: proc(
	pat: string,
	g_start, g_end: int,
	min_r, max_r, count: int,
	txt: string,
	t_pos, t_len: int,
	next_p, p_end: int,
	steps: ^int,
) -> bool {
	steps^ += 1
	if steps^ > 20000 {
		return false
	}
	if count >= min_r {
		if rx_match_seq(pat, next_p, p_end, txt, t_pos, t_len, steps) {
			return true
		}
	}
	if max_r >= 0 && count >= max_r {
		return false
	}
	for pos := t_pos; pos <= t_len; pos += 1 {
		if pos == t_pos && count >= min_r {
			continue
		}
		if rx_match_branches_exact(pat, g_start, g_end, txt, t_pos, pos, steps) {
			if rx_match_group(pat, g_start, g_end, min_r, max_r, count + 1, txt, pos, t_len, next_p, p_end, steps) {
				return true
			}
		}
	}
	return false
}

@(private = "file")
rx_match_seq :: proc(
	pat: string,
	p_pos, p_end: int,
	txt: string,
	t_pos, t_len: int,
	steps: ^int,
) -> bool {
	steps^ += 1
	if steps^ > 20000 {
		return false
	}
	if p_pos >= p_end {
		return true
	}
	c := pat[p_pos]
	if c == '^' {
		return t_pos == 0 && rx_match_seq(pat, p_pos + 1, p_end, txt, t_pos, t_len, steps)
	}
	if c == '$' {
		return t_pos == t_len && rx_match_seq(pat, p_pos + 1, p_end, txt, t_pos, t_len, steps)
	}
	a_start := p_pos
	a_end := p_pos + 1
	is_group := false
	if c == '\\' && p_pos + 1 < p_end {
		a_end = p_pos + 2
	} else if c == '[' {
		ce := rx_find_class_end(pat, p_pos + 1, p_end)
		if ce < 0 {
			return false
		}
		a_end = ce + 1
	} else if c == '(' {
		ge := rx_find_group_end(pat, p_pos, p_end)
		if ge < 0 {
			return false
		}
		a_end = ge + 1
		is_group = true
	}
	min_r, max_r, next_p := rx_parse_quant(pat, a_end, p_end)
	if is_group {
		return rx_match_group(pat, a_start + 1, a_end - 1, min_r, max_r, 0, txt, t_pos, t_len, next_p, p_end, steps)
	}
	max_possible := 0
	for t_pos + max_possible < t_len {
		if max_r >= 0 && max_possible >= max_r {
			break
		}
		if rx_match_atom(pat, a_start, a_end, txt[t_pos + max_possible]) {
			max_possible += 1
		} else {
			break
		}
	}
	for k := max_possible; k >= min_r; k -= 1 {
		if rx_match_seq(pat, next_p, p_end, txt, t_pos + k, t_len, steps) {
			return true
		}
	}
	return false
}

regex_match :: proc(pat: string, txt: string) -> bool {
	steps := 0
	if len(pat) > 0 && pat[0] == '^' {
		return rx_match_branches(pat, 0, len(pat), txt, 0, len(txt), &steps)
	}
	for start := 0; start <= len(txt); start += 1 {
		if rx_match_branches(pat, 0, len(pat), txt, start, len(txt), &steps) {
			return true
		}
	}
	return false
}

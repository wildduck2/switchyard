import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the three repetition operators, as the Reference states them */
const OPERATORS: [string, string][] = [
  ["*", "any number of repetitions, none included"],
  ["+", "any number, but at least one"],
  ["?", "zero or one — and no separator is allowed"],
]

/** one call matched by a repetition, and the code the transcriber writes for each item */
export function MacroRepetition({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 604"
      label="How a repetition matches a call and writes code for each item. The call is my_vec of 1, 2, 3. The matcher is a dollar sign, an opening parenthesis, dollar x colon expr, a closing parenthesis, a comma and a star. The parentheses hold the tokens to be repeated; the comma between the closing parenthesis and the star is the separator, which goes there and nowhere else; and the star is the operator. Matching binds the metavariable x to each expression in turn: to 1, to 2 and to 3. The transcriber is a dollar sign, an opening parenthesis, v dot push of dollar x followed by a semicolon, a closing parenthesis, and a star. It writes its body once for each binding, in order, giving v dot push of 1, v dot push of 2 and v dot push of 3. There is no separator in the transcriber because the semicolon is inside the parentheses, part of what is repeated. The three operators are star, any number of repetitions including none; plus, any number but at least one; and question mark, zero or one, which allows no separator. A separator may be any token that is not a delimiter or an operator, which is why plus cannot be one, and comma and semicolon are the usual choices. At the bottom, what the empty call expands to: let mut v equals Vec new, then v, with nothing between them, so the unused_mut lint fires and points at the macro and at the call site, because a lint reads the code each call became."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        the call
      </Text>
      <Box x={20} y={40} w={300} h={56} r={6} tone="strong" label="my_vec![1, 2, 3]" mono />
      <Text x={20} y={124} anchor="start" muted size={12.5}>
        the matcher
      </Text>
      <Box x={20} y={140} w={300} h={56} r={4} tone="accent" label="($($x:expr),*)" mono />
      <Arrow
        points={[
          [170, 96],
          [170, 136],
        ]}
        tone="strong"
      />
      <Box x={348} y={140} w={190} h={56} r={4} tone="muted" label="$( … )" sub="what repeats" mono />
      <Box x={554} y={140} w={190} h={56} r={4} tone="muted" label="," sub="the separator" mono />
      <Box x={760} y={140} w={200} h={56} r={4} tone="muted" label="*" sub="the operator" mono />
      <Text x={20} y={228} anchor="start" muted size={12.5}>
        one binding of $x for each item
      </Text>
      {["1", "2", "3"].map((item, i) => (
        <Box key={item} x={20 + i * 160} y={244} w={140} h={48} r={4} tone="success" label={`$x = ${item}`} mono />
      ))}
      <Text x={20} y={324} anchor="start" muted size={12.5}>
        the transcriber, written once for each binding
      </Text>
      <Box x={20} y={340} w={300} h={56} r={4} tone="accent" label="$(v.push($x);)*" sub="the ; is inside, so there is no separator" mono />
      <Arrow
        points={[
          [320, 368],
          [360, 368],
        ]}
        tone="success"
      />
      <Box x={360} y={340} w={600} h={56} r={4} tone="success" label="v.push(1); v.push(2); v.push(3);" mono />
      <Text x={20} y={428} anchor="start" bold size={14}>
        the three operators
      </Text>
      {OPERATORS.map(([op, means], i) => (
        <g key={op}>
          <Box x={20} y={446 + i * 50} w={60} h={42} r={4} tone="strong" label={op} mono />
          <Box x={90} y={446 + i * 50} w={870} h={42} r={4} tone="plain" label={means} />
        </g>
      ))}
    </Figure>
  )
}

/** three crates and one token stream: what a derive reads, what it may write, and where the code lands */
export function DerivePipeline({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 560"
      label="What a derive macro reads and what it may write. The user's crate has the line hash derive HelloMacro above struct Pancakes. The compiler hands the derive the token stream of the item it is on. The derive crate, which is a crate of its own with proc-macro set to true in its manifest, parses those tokens with syn into a DeriveInput holding the type's name, its generics and its data, builds the code it wants with quote, and returns a token stream. The Reference sets two rules on that stream: the output must be a possibly empty set of items, and those items are appended following the input item within the same module or block. So a derive never changes the type it is on; it reads the type and adds an impl after it. On the right, the three crates: hello_macro holds the trait, hello_macro_derive holds the derive, and pancakes uses both. The trait and the derive share a name without clashing, because a trait lives in the type namespace and a macro in the macro namespace. At the bottom, what cargo expand shows afterwards: struct Pancakes exactly as it was written, and then the impl, with stringify of Pancakes already turned into the string Pancakes."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        in: the tokens of the item the attribute is on
      </Text>
      <Box
        x={20}
        y={42}
        w={620}
        h={70}
        r={6}
        tone="strong"
        label="#[derive(HelloMacro)] struct Pancakes;"
        sub="the item, as tokens — nothing parsed yet"
        mono
      />
      <Arrow
        points={[
          [330, 112],
          [330, 144],
        ]}
        tone="strong"
      />
      <Box
        x={20}
        y={144}
        w={620}
        h={64}
        r={4}
        tone="accent"
        label="syn::parse_macro_input!(input as DeriveInput)"
        sub="ident, generics, data — Rust, parsed into a value"
        mono
      />
      <Arrow
        points={[
          [330, 208],
          [330, 240],
        ]}
      />
      <Box
        x={20}
        y={240}
        w={620}
        h={64}
        r={4}
        tone="accent"
        label="quote! { impl HelloMacro for #name { … } }"
        sub="a value, written back out as tokens"
        mono
      />
      <Arrow
        points={[
          [330, 304],
          [330, 336],
        ]}
        tone="success"
      />
      <Box
        x={20}
        y={336}
        w={620}
        h={64}
        r={4}
        tone="success"
        label="out: a set of items, appended after the input item"
        sub="in the same module or block — the item itself is untouched"
        mono
      />
      <Text x={960} y={24} anchor="end" bold size={14}>
        three crates
      </Text>
      <Box x={680} y={42} w={280} h={64} r={4} tone="plain" label="hello_macro" sub="the trait" mono />
      <Box x={680} y={122} w={280} h={64} r={4} tone="plain" label="hello_macro_derive" sub="proc-macro = true" mono />
      <Box x={680} y={202} w={280} h={64} r={4} tone="plain" label="pancakes" sub="uses both, by the same name" mono />
      <Box
        x={680}
        y={290}
        w={280}
        h={110}
        r={4}
        tone="muted"
        label="one name, two namespaces"
        sub="a trait is a type, a derive is a macro, so the imports do not clash"
      />
      <Box
        x={20}
        y={424}
        w={940}
        h={116}
        r={6}
        tone="muted"
        label="cargo expand, afterwards"
        sub="struct Pancakes; then impl HelloMacro for Pancakes, with stringify!(Pancakes) already the string"
        mono
        align="top"
      />
    </Figure>
  )
}

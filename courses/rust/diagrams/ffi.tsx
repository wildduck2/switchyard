import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** the rules the three crossings come down to */
const RULES: string[] = [
  "a Rust String may hold a 0 byte anywhere; CString::new refuses one and says where it was",
  "a C string has no length of its own: it ends at the first NUL, which is why strlen answered 8 for 9 bytes",
  "a pointer from into_raw comes back to from_raw exactly once — LeakSanitizer found 36 bytes in 3 objects when it did not",
]

/** strings crossing the boundary: borrowed each way, owned one way, and who frees */
export function StringsAcrossTheBoundary({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 640"
      label="Strings crossing the boundary between Rust and C, with Rust on the left and C on the right. The first crossing is borrowed, Rust to C: CString new of hello comma C copies the text and adds the NUL, nine bytes in all, and as_ptr gives a const c_char pointer that C may read while the CString is alive and unchanged, so strlen answers 8 and puts prints the line. The second is borrowed the other way: C passes a const char pointer, and CStr from_ptr borrows it, unsafely, because the caller is the one promising it is a C string, and to_string_lossy makes something Rust can use without taking the memory over. The third hands ownership out: CString into_raw gives C a char pointer that C now owns, and the only way back is names_free, which rebuilds the CString with from_raw and drops it. Below, the three rules all of this comes down to: a Rust String may hold a zero byte anywhere, so CString new refuses one and says where it was; a C string has no length of its own and ends at the first NUL, which is why strlen answered 8 for 9 bytes; and a pointer from into_raw comes back to from_raw exactly once, or it leaks, which LeakSanitizer reported as 36 bytes in 3 objects for three forgotten greetings."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        Rust
      </Text>
      <Text x={960} y={24} anchor="end" bold size={14}>
        C
      </Text>
      <Box x={489} y={40} w={2} h={400} r={0} tone="muted" />
      <Box x={20} y={44} w={450} h={96} r={4} tone="accent" label='CString::new("hello, C")' sub="the text, copied, and a NUL after it: 9 bytes" mono />
      <Arrow
        points={[
          [470, 92],
          [510, 92],
        ]}
        label="as_ptr()"
        labelAt={[490, 70]}
      />
      <Box x={510} y={44} w={450} h={96} r={4} tone="plain" label="strlen(s) → 8,  puts(s)" sub="reads up to the NUL, while the CString is alive" mono />
      <Box x={510} y={164} w={450} h={96} r={4} tone="plain" label="const char *name" sub="C allocated it, and C keeps it" mono />
      <Arrow
        points={[
          [510, 212],
          [470, 212],
        ]}
        label="from_ptr()"
        labelAt={[490, 190]}
      />
      <Box
        x={20}
        y={164}
        w={450}
        h={96}
        r={4}
        tone="accent"
        label="CStr::from_ptr(name).to_string_lossy()"
        sub="borrowed, unsafely: the caller promises a C string"
        mono
      />
      <Box
        x={20}
        y={284}
        w={450}
        h={96}
        r={4}
        tone="success"
        label="CString::into_raw()"
        sub="ownership leaves Rust, and the pointer is all that is left"
        mono
      />
      <Arrow
        points={[
          [470, 316],
          [510, 316],
        ]}
        tone="success"
      />
      <Box x={510} y={284} w={450} h={96} r={4} tone="success" label="char *greeting" sub="the caller owns it now" mono />
      <Arrow
        points={[
          [510, 356],
          [470, 356],
        ]}
        tone="danger"
        dashed
        label="names_free → from_raw, dropped"
        labelAt={[490, 404]}
      />
      <Text x={20} y={470} anchor="start" bold size={14}>
        what it all comes down to
      </Text>
      {RULES.map((rule, i) => (
        <Box key={rule} x={20} y={488 + i * 52} w={940} h={44} r={4} tone="muted" label={rule} />
      ))}
    </Figure>
  )
}

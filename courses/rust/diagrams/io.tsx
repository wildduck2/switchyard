import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** how many system calls the same bytes cost, reading and writing, and what decides the number */
export function BufferAndSyscalls({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 552"
      label="How many system calls the same bytes cost. At the top, reading three megabytes into a buffer of one mebibyte: with the file itself as standard input, read fills the buffer, so it takes three calls of 1048576 bytes and a fourth that returns 0, the end of the stream. With cat and a pipe in between, each read returns only what is in the pipe, which holds 65536 bytes on Linux, so the same 3145728 bytes take 48 calls with data and a 49th that returns 0. How much a read returns depends on what is at the other end, which is why read_exact, read_to_end and read_line exist: they are the loop you would otherwise write. At the bottom, writing a thousand lines, 8893 bytes in all. With println the handle is a LineWriter, which flushes at every newline, so the thousand lines are a thousand calls to write, whether standard output is a terminal, a file, a pipe or /dev/null. Through a BufWriter wrapping the locked standard output, which keeps 8 kibibytes, the same lines are two calls: one when the buffer filled and one at flush. Linux counts the calls as syscw in /proc/self/io, and through cargo run the count is five rather than two, because cargo replaces its own process with the program and the writes it made first are still in the count."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        reading: what a read returns depends on the other end
      </Text>
      <Box x={20} y={42} w={300} h={134} r={6} tone="strong" label="let mut buf = vec![0; 1 << 20];" sub="one mebibyte, asked to fill, 3 MiB to read" mono />
      <Arrow
        points={[
          [320, 76],
          [360, 76],
        ]}
      />
      <Arrow
        points={[
          [320, 142],
          [360, 142],
        ]}
      />
      <Box x={360} y={42} w={280} h={60} r={4} tone="accent" label="< run.log" sub="the file is standard input" mono />
      <Box x={360} y={116} w={280} h={60} r={4} tone="accent" label="cat run.log |" sub="a pipe is standard input" mono />
      <Arrow
        points={[
          [640, 72],
          [680, 72],
        ]}
        tone="success"
      />
      <Arrow
        points={[
          [640, 146],
          [680, 146],
        ]}
      />
      <Box x={680} y={42} w={280} h={60} r={4} tone="success" label="4 reads" sub="the largest 1048576 bytes" mono />
      <Box x={680} y={116} w={280} h={60} r={4} tone="warning" label="49 reads" sub="the largest 65536: what the pipe holds" mono />
      <Box
        x={20}
        y={192}
        w={940}
        h={52}
        r={6}
        tone="muted"
        label="3145728 bytes either way — read_exact, read_to_end and read_line are that loop, already written"
        mono
      />
      <Text x={20} y={288} anchor="start" bold size={14}>
        writing: where the system calls go
      </Text>
      <Box x={20} y={306} w={300} h={144} r={6} tone="strong" label="1000 lines" sub="8893 bytes in all" mono />
      <Arrow
        points={[
          [320, 340],
          [360, 340],
        ]}
      />
      <Arrow
        points={[
          [320, 416],
          [360, 416],
        ]}
      />
      <Box x={360} y={306} w={300} h={64} r={4} tone="accent" label="println!" sub="stdout is a LineWriter: flushed at every newline" mono />
      <Box x={360} y={386} w={300} h={64} r={4} tone="accent" label="BufWriter::new(stdout().lock())" sub="8 KiB, written out in batches" mono />
      <Arrow
        points={[
          [660, 338],
          [700, 338],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [660, 418],
          [700, 418],
        ]}
        tone="success"
      />
      <Box x={700} y={306} w={260} h={64} r={4} tone="danger" label="1000 calls to write" sub="one for each line" mono />
      <Box x={700} y={386} w={260} h={64} r={4} tone="success" label="2 calls to write" sub="the buffer, then the flush" mono />
      <Box
        x={20}
        y={466}
        w={940}
        h={66}
        r={6}
        tone="muted"
        label="counted as syscw in /proc/self/io"
        sub="through cargo run it reads 5: cargo replaces its own process, so the writes it made first are in the count"
        mono
      />
    </Figure>
  )
}

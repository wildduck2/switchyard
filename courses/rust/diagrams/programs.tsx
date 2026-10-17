import { Arrow, Box, Figure, Text } from "@switchyard/diagrams"

/** one line of a log, from the file it was read in to the status the process exits with */
export function LogqPipeline({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 660"
      label="One line of a log on its way through logq. At the top, the input: each FILE in order, a line at a time, and standard input for no FILE at all or for a FILE written as a single dash. Down the left, the work, each step a module of the library: record parses the line into a Record with its time, level, message and other fields, keeping the line as it was read for the json format; filter decides whether to keep it, by the minimum level, by every FIELD equals VALUE condition, and by the since and until times, which are compared as text because times in UTC with this form sort as text; format writes what is kept, as a line of text with the level padded to five characters and the other fields sorted by name, as the record's own JSON line, or as nothing at all until the count is printed at the end. Down the right, what goes to standard error instead: a file that cannot be read is reported as logq colon FILE colon message and the other files are still read; a line that is not a record is reported as logq colon FILE colon LINE colon message, with the line number counted from 1, and the line is skipped; a usage error, like an unknown option, is reported by clap. At the bottom, the exit status: 0 if any record was kept, 1 if none was, 2 if there was an error, and an error wins over records that were kept. When what reads the output stops early, like head -n 1, logq stops quietly with status 0. The split is the Book's advice for binaries: main.rs parses the arguments, calls the library and turns errors into messages and exit codes, while record, filter and format live in lib.rs, where tests can call them without starting a process."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        src/main.rs: the arguments, the files, the messages, the status
      </Text>
      <Box
        x={20}
        y={40}
        w={560}
        h={56}
        r={6}
        tone="strong"
        label="logq [OPTIONS] [FILE]..."
        sub="each FILE in order, a line at a time; no FILE, or -, is standard input"
        mono
      />
      <Text x={20} y={120} anchor="start" muted size={12.5}>
        src/lib.rs: the work, where a test can call it
      </Text>
      <Box x={20} y={136} w={560} h={64} r={4} tone="accent" label="record::Record" sub="ts, level, msg, the other fields, and the line as it was read" mono />
      <Arrow
        points={[
          [300, 200],
          [300, 228],
        ]}
      />
      <Box
        x={20}
        y={228}
        w={560}
        h={64}
        r={4}
        tone="accent"
        label="filter::Filter"
        sub="--level, every --where FIELD=VALUE, --since and --until as text"
        mono
      />
      <Arrow
        points={[
          [300, 292],
          [300, 320],
        ]}
      />
      <Box x={20} y={320} w={560} h={64} r={4} tone="accent" label="format::Format" sub="text, json or count — LOGQ_FORMAT when -f is not given" mono />
      <Arrow
        points={[
          [300, 384],
          [300, 412],
        ]}
        tone="success"
      />
      <Box x={20} y={412} w={560} h={48} r={4} tone="success" label="standard output" mono />
      <Text x={960} y={120} anchor="end" muted size={12.5}>
        standard error, and the run goes on
      </Text>
      <Box x={620} y={136} w={340} h={64} r={4} tone="danger" label="logq: FILE: MESSAGE" sub="that file is skipped, the others are read" mono />
      <Box x={620} y={228} w={340} h={64} r={4} tone="danger" label="logq: FILE:LINE: MESSAGE" sub="the line is skipped, counted from 1; stdin is -" mono />
      <Box x={620} y={320} w={340} h={64} r={4} tone="danger" label="clap: a usage error" sub="an unknown option or level" mono />
      <Arrow
        points={[
          [580, 168],
          [620, 168],
        ]}
        tone="danger"
      />
      <Arrow
        points={[
          [580, 260],
          [620, 260],
        ]}
        tone="danger"
      />
      <Text x={20} y={496} anchor="start" bold size={14}>
        and the status the shell sees
      </Text>
      <Box x={20} y={514} w={300} h={60} r={4} tone="success" label="0" sub="a record was kept" mono />
      <Box x={340} y={514} w={300} h={60} r={4} tone="warning" label="1" sub="none was" mono />
      <Box x={660} y={514} w={300} h={60} r={4} tone="danger" label="2" sub="an error — it wins over kept records" mono />
      <Box x={20} y={590} w={940} h={52} r={6} tone="muted" label="head -n 1 closes the pipe: logq stops quietly, status 0" mono />
    </Figure>
  )
}

/** what the Book's refactoring leaves in main and what it moves to the library, with the four problems it answers */
export function MainAndLibrary({ caption }: { caption?: string }) {
  return (
    <Figure
      viewBox="0 0 980 560"
      label="How minigrep is split after the Book's refactoring. On the left, src/main.rs keeps four things: collecting the arguments with env args collect, calling Config build and, if it returns an error, printing Problem parsing arguments and leaving with process exit 1; calling run; and, if run returns an error, printing Application error and leaving with process exit 1. On the right, src/lib.rs holds the rest: the Config struct with its query and file path, Config build, which returns a Result rather than indexing past the end of the arguments, run, which reads the file and returns a boxed error, and search, the function with the lifetime that ties the returned lines to the contents it searched. A test can call every item on the right and none of the ones on the left, which is the reason for the split. At the bottom, the four problems the refactoring answers: main doing the parsing and the reading, the configuration values scattered in one scope, every file error printing the same sentence, and too few arguments panicking with index out of bounds, which exits 101 with a message meant for programmers."
      caption={caption}
    >
      <Text x={20} y={24} anchor="start" bold size={14}>
        src/main.rs — what a test cannot call
      </Text>
      <Text x={960} y={24} anchor="end" bold size={14}>
        src/lib.rs — what it can
      </Text>
      <Box x={20} y={44} w={440} h={64} r={4} tone="plain" label="env::args().collect()" sub="the arguments, as Vec<String>" mono />
      <Arrow
        points={[
          [240, 108],
          [240, 136],
        ]}
      />
      <Box x={20} y={136} w={440} h={64} r={4} tone="plain" label="Config::build(&args)" sub="Err → Problem parsing arguments: {err}, exit 1" mono />
      <Arrow
        points={[
          [240, 200],
          [240, 228],
        ]}
      />
      <Box x={20} y={228} w={440} h={64} r={4} tone="plain" label="run(config)" sub="Err → Application error: {e}, exit 1" mono />
      <Box x={520} y={44} w={440} h={64} r={4} tone="accent" label="struct Config { query, file_path }" sub="the configuration, in one place" mono />
      <Box
        x={520}
        y={136}
        w={440}
        h={64}
        r={4}
        tone="accent"
        label="Config::build → Result<Config, &'static str>"
        sub="not enough arguments, instead of a panic"
        mono
      />
      <Box
        x={520}
        y={228}
        w={440}
        h={64}
        r={4}
        tone="accent"
        label="run → Result<(), Box<dyn Error>>"
        sub="reads the file, and ? carries the real error up"
        mono
      />
      <Box
        x={520}
        y={320}
        w={440}
        h={64}
        r={4}
        tone="success"
        label="search<'a>(query, contents) -> Vec<&'a str>"
        sub="the work, and the lesson's tests"
        mono
      />
      <Arrow
        points={[
          [460, 260],
          [500, 260],
          [500, 352],
          [520, 352],
        ]}
        dashed
        label="calls"
        labelAt={[470, 310]}
      />
      <Text x={20} y={420} anchor="start" bold size={14}>
        the four problems it answers
      </Text>
      <Box x={20} y={438} w={230} h={100} r={4} tone="danger" label="main did everything" sub="parsing and reading in one function" />
      <Box x={262} y={438} w={230} h={100} r={4} tone="danger" label="loose variables" sub="query, file_path and contents in one scope" />
      <Box x={504} y={438} w={230} h={100} r={4} tone="danger" label="one message for every error" sub="whatever went wrong reading the file" />
      <Box x={746} y={438} w={214} h={100} r={4} tone="danger" label="a panic for no arguments" sub="index out of bounds, exit 101" />
    </Figure>
  )
}

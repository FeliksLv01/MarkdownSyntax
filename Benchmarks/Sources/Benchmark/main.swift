try runBenchmark(specPath: CommandLine.arguments[1], focused: CommandLine.arguments.contains("--focused")) { print($0) }

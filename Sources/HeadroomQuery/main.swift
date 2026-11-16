import Foundation
import HeadroomQueryCore

// Nur Socket → stdout (NETZ §2). Logik und Grenzen stehen in HeadroomQueryCore, damit sie testbar sind.
let outcome = QueryClient.run(arguments: Array(CommandLine.arguments.dropFirst()),
                              socketPath: QueryPaths.defaultSocket())
FileHandle.standardOutput.write(outcome.stdout)
if !outcome.stderr.isEmpty { FileHandle.standardError.write(Data((outcome.stderr + "\n").utf8)) }
exit(outcome.exitCode)

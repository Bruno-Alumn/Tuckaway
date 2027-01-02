//
//  main.swift
//  Tuckaway
//

import AppKit

#if DEBUG
// Before AppKit starts: it tells other apps about this one, and reads its settings.
if TestRun.isActive { TestRun.isolate() }
#endif
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)

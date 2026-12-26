import Foundation

/// This module's `NSLog`: the SDK's own, which the console tools read too (NativeLogTee.swift).
func NSLog(_ format: String, _ args: CVarArg...) { ripulTeeLog(format, args) }

import Foundation

/// The C library's calls by names that no method hides. Darwin's could be
/// called with the module's name in front; on Linux that name varies.
public func sysOpen(_ path: String, _ flags: Int32, _ mode: mode_t) -> Int32 { open(path, flags, mode) }
public func sysRead(_ fd: Int32, _ to: UnsafeMutableRawPointer, _ n: Int) -> Int { read(fd, to, n) }
public func sysWrite(_ fd: Int32, _ from: UnsafeRawPointer, _ n: Int) -> Int { write(fd, from, n) }
@discardableResult public func sysClose(_ fd: Int32) -> Int32 { close(fd) }
@discardableResult public func sysKill(_ pid: pid_t, _ signal: Int32) -> Int32 { kill(pid, signal) }
public func sysConnect(_ fd: Int32, _ to: UnsafePointer<sockaddr>, _ n: socklen_t) -> Int32 { connect(fd, to, n) }
public func sysListen(_ fd: Int32, _ backlog: Int32) -> Int32 { listen(fd, backlog) }
public func sysAccept(_ fd: Int32) -> Int32 { accept(fd, nil, nil) }

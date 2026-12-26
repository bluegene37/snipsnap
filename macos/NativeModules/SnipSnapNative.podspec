Pod::Spec.new do |s|
  s.name             = 'SnipSnapNative'
  s.version          = '1.0.0'
  s.summary          = 'Native macOS capture, overlay, and video helpers for SnipSnap.'
  s.description      = 'Local CocoaPods module holding native macOS AppKit, AVFoundation, and ScreenCaptureKit helpers for SnipSnap.'
  s.homepage         = 'https://example.com'
  s.license          = { :type => 'MIT' }
  s.author           = { 'SnipSnap' => 'dev@example.com' }
  s.source           = { :path => '.' }

  s.platform         = :osx, '13.0'
  s.swift_version    = '5.0'
  s.source_files     = 'Sources/**/*.swift'

  s.dependency 'FlutterMacOS'
  s.frameworks       = [
    'AppKit',
    'AVFoundation',
    'Carbon',
    'CoreAudio',
    'CoreGraphics',
    'CoreMedia',
    'CoreVideo',
    'ImageIO',
    'ScreenCaptureKit',
    'UniformTypeIdentifiers'
  ]
end

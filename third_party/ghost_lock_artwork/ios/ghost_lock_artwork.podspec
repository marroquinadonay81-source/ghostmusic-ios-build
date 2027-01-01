Pod::Spec.new do |s|
  s.name             = 'ghost_lock_artwork'
  s.version          = '0.1.0'
  s.summary          = 'GhostMusic animated lock screen artwork'
  s.description      = 'Animated artwork for the iOS 26 lock screen via MPMediaItemAnimatedArtwork.'
  s.homepage         = 'https://github.com/ghostmusic'
  s.license          = { :type => 'MIT' }
  s.author           = { 'GhostMusic' => 'ghostmusic@users.noreply.github.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.frameworks       = 'MediaPlayer', 'AVFoundation', 'AVKit', 'UIKit', 'MediaToolbox', 'CoreMedia', 'CoreVideo', 'QuartzCore'
  s.swift_version    = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end

# The engine for CocoaPods, such as for React Native apps. It builds what Package.swift's
# HapticsEngine product does as one pod

Pod::Spec.new do |s|
  s.name         = "HapticsEngine"
  s.version      = "0.1.0"
  s.summary      = "Plays haptic files with linked media on iOS, for players of their formats"
  s.homepage     = "https://github.com/HapticlabsIO/swift-haptics-engine"
  s.license      = { :type => "MIT", :file => "LICENSE" }
  s.authors      = "Hapticlabs GmbH"

  s.ios.deployment_target = "15.0"
  s.swift_version = "5.9"
  s.source       = { :git => "https://github.com/HapticlabsIO/swift-haptics-engine.git", :tag => "v#{s.version}" }

  s.source_files = "Sources/HapticsEngine/**/*.swift"
  s.frameworks   = "AVFoundation", "CoreHaptics"
end

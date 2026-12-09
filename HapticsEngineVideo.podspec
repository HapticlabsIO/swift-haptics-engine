# The video views of Package.swift's HapticsEngineVideo product as a pod, such as for React Native
# apps, released along with the HapticsEngine pod from the same tag

Pod::Spec.new do |s|
  s.name         = "HapticsEngineVideo"
  s.version      = "0.1.0"
  s.summary      = "Shows the videos of haptic files in sync with their haptics on iOS"
  s.homepage     = "https://github.com/HapticlabsIO/swift-haptics-engine"
  s.license      = { :type => "MIT", :file => "LICENSE" }
  s.authors      = "Hapticlabs GmbH"

  s.ios.deployment_target = "15.0"
  s.swift_version = "5.9"
  s.source       = { :git => "https://github.com/HapticlabsIO/swift-haptics-engine.git", :tag => "v#{s.version}" }

  s.source_files = "Sources/HapticsEngineVideo/**/*.swift"
  s.dependency "HapticsEngine", s.version.to_s
end

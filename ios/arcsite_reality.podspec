Pod::Spec.new do |s|
  s.name             = 'arcsite_reality'
  s.version          = '0.1.0'
  s.summary          = 'ArcSite AR features (AR Fence) as a Flutter plugin.'
  s.homepage         = 'https://github.com/Arctuition/ArcSiteReality'
  s.license          = { :type => 'Proprietary' }
  s.author           = 'Arctuition, Inc.'
  s.source           = { :path => '.' }
  s.dependency 'Flutter'
  s.platform         = :ios, '15.0'
  s.swift_version    = '5.9'
  s.frameworks       = 'ARKit', 'RealityKit', 'Metal', 'SceneKit', 'Photos'

  # One module under CocoaPods: the native kit and the plugin glue compile together. The .metal file is listed as a
  # source so Xcode compiles it into the framework's default.metallib.
  s.source_files     = 'Classes/**/*.swift', 'ArcSiteRealityKit/Sources/**/*.{swift,metal}'
  s.resource_bundles = {
    'ArcSiteRealityKit' => [
      'ArcSiteRealityKit/Sources/ArcSiteRealityKit/Resources/*.xcassets',
      'ArcSiteRealityKit/Sources/ArcSiteRealityKit/Resources/FenceKit',
      'ArcSiteRealityKit/Sources/ArcSiteRealityKit/Resources/PrivacyInfo.xcprivacy',
    ],
  }
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end

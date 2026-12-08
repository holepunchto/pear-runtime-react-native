Pod::Spec.new do |s|
  s.name = 'PearOtaBoot'
  s.version = '1.0.0'
  s.summary = 'Pear OTA bundle selection and confirmation'
  s.homepage = 'https://github.com/holepunchto/pear-runtime-react-native'
  s.license = 'Apache-2.0'
  s.author = 'Holepunch Inc'
  s.source = { :git => 'https://github.com/holepunchto/pear-runtime-react-native.git' }
  s.platform = :ios, '15.1'
  s.swift_version = '5.9'
  s.static_framework = true
  s.dependency 'ExpoModulesCore'
  s.source_files = '*.swift'
end

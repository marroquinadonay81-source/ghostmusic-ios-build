# Agrega la extensión de widgets al proyecto de iOS que crea Flutter.
require 'xcodeproj'
require 'fileutils'

FileUtils.mkdir_p('ios/GhostWidgets')
%w[GhostShared.swift GhostWidgets.swift].each { |f| FileUtils.cp("ios_extra/#{f}", "ios/GhostWidgets/#{f}") }
version = File.read('pubspec.yaml')[/^version:\s*([0-9.]+)/, 1]
info = File.read('ios_extra/GhostWidgets-Info.plist')
           .sub('__VERSION__', version).sub('__BUILD__', ENV.fetch('BUILD_NUMBER'))
File.write('ios/GhostWidgets/Info.plist', info)

project = Xcodeproj::Project.open('ios/Runner.xcodeproj')
runner = project.targets.find { |t| t.name == 'Runner' }
ext = project.new_target(:app_extension, 'GhostWidgets', :ios, '18.0', nil, :swift)
group = project.main_group.new_group('GhostWidgets', 'GhostWidgets')
ext.add_file_references(%w[GhostShared.swift GhostWidgets.swift].map { |f| group.new_file(f) })
# Sprites pixel-art de Spike para los widgets de iPhone.
spike_files = Dir['ios_extra/spike*.png'].sort.map { |f| File.basename(f) }
spike_files.each do |f|
  FileUtils.cp("ios_extra/#{f}", "ios/GhostWidgets/#{f}")
  ext.resources_build_phase.add_file_reference(group.new_file(f))
end
puts "Sprites de Spike en GhostWidgets: #{spike_files.size}"
group.new_file('Info.plist')

ext.build_configurations.each do |c|
  s = c.build_settings
  s['PRODUCT_NAME'] = 'GhostWidgets'
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.ghostmusic.ghostMusic.widgets'
  s['INFOPLIST_FILE'] = 'GhostWidgets/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
  s['SWIFT_VERSION'] = '5.0'
  s['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = 'GHOST_WIDGET'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['APPLICATION_EXTENSION_API_ONLY'] = 'YES'
  s['SKIP_INSTALL'] = 'YES'
  s['ENABLE_BITCODE'] = 'NO'
  s['DEVELOPMENT_LANGUAGE'] = 'es'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
  s['CODE_SIGNING_ALLOWED'] = 'NO'
  s['CODE_SIGNING_REQUIRED'] = 'NO'
  s['CODE_SIGN_IDENTITY'] = ''
end

# Íconos para elegir: cada Icono*.png de ios_extra entra como un ícono más.
icons = Dir['ios_extra/Icono*.png'].sort.map { |f| File.basename(f, '.png') }
icons.each do |name|
  dir = "ios/Runner/Assets.xcassets/#{name}.appiconset"
  FileUtils.mkdir_p(dir)
  FileUtils.cp("ios_extra/#{name}.png", "#{dir}/#{name}.png")
  File.write("#{dir}/Contents.json", <<~JSON)
    {
      "images" : [
        { "filename" : "#{name}.png", "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
      ],
      "info" : { "author" : "xcode", "version" : 1 }
    }
  JSON
end
runner.build_configurations.each do |c|
  c.build_settings['ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES'] = icons.join(' ')
end
puts "Iconos para elegir: #{icons.join(', ')}"

runner.add_dependency(ext)
embed = runner.new_copy_files_build_phase('Embed Foundation Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
file = embed.add_file_reference(ext.product_reference)
file.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
# Antes de los scripts de Flutter; si no, Xcode se queja de un ciclo.
script = runner.build_phases.index { |p| p.respond_to?(:name) && p.name == 'Run Script' } || 0
runner.build_phases.move(embed, script)
project.save
puts runner.build_phases.map(&:display_name).join(' > ')

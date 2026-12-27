# Converts Sonara's Android vector drawables into Xcode Icon Composer resources.
require 'json'
require 'fileutils'
require 'tmpdir'

# From the repository root, add --macos to update the Dock and fallback
# images too. Select a full Xcode installation via DEVELOPER_DIR.
abort 'Usage: ruby apps/android/ios/Tools/icons.rb [--macos]' unless [[], ['--macos']].include?(ARGV)
DESKTOP = File.expand_path('../../../desktop', __dir__)

# Xcode's Mac renditions include the Dock inset and small-size adjustments.
def macos_exports(icon, number)
  runner = "#{DESKTOP}/macos/Runner"
  folder = "#{DESKTOP}/assets/macos_app_icons"
  FileUtils.mkdir_p(folder)
  Dir.mktmpdir('sonara-icon') do |dir|
    name = File.basename(icon, '.icon')
    system('xcrun', 'actool', icon, '--compile', dir, '--platform', 'macosx',
           '--target-device', 'mac', '--minimum-deployment-target', '12.0',
           '--app-icon', name, '--standalone-icon-behavior', 'all',
           '--output-partial-info-plist', "#{dir}/icons.plist",
           '--output-format', 'human-readable-text', '--warnings', exception: true)
    set = "#{dir}/AppIcon.iconset"
    system('iconutil', '--convert', 'iconset', "#{dir}/#{name}.icns", '-o', set, exception: true)
    FileUtils.cp("#{set}/icon_512x512.png", "#{folder}/#{number}.png")
    next unless number == 3

    FileUtils.cp_r(icon, runner)
    legacy = "#{runner}/Assets.xcassets/AppIcon.appiconset"
    JSON.parse(File.read("#{legacy}/Contents.json")).fetch('images').each do |image|
      suffix = image['scale'] == '2x' ? '@2x' : ''
      FileUtils.cp("#{set}/icon_#{image['size']}#{suffix}.png", "#{legacy}/#{image['filename']}")
    end
  end
end

Dir.chdir(File.expand_path('../Runner', __dir__))
source = '../../android/app/src/main/res/drawable'
outlines = {}
(1..12).each do |index|
  path = "Icons/#{index == 3 ? 'AppIcon' : "Pulse#{index}"}.icon"
  FileUtils.mkdir_p("#{path}/Assets")
  vector = File.read("#{source}/pulse_#{index}.xml")
  colors = File.read("#{source}/pulse_bg_#{index}.xml").scan(/#[0-9a-f]{6}/i)
  gradient = colors.map { |color| 'extended-srgb:' + color.scan(/[a-f0-9]{2}/i).map { |hex| format('%.5f', hex.hex/255.0) }.join(',') + ',1.00000' }
  layers = []
  paths = vector.scan(/android:strokeColor="(#[0-9a-f]{6})" android:strokeWidth="(\d+)".*?android:pathData="([^"]+)"/i)
  raise 'Unexpected Android vector format' unless paths.size == 2 && colors.size == 2
  shapes = paths.map do |color, width, data|
    %(<path d="#{data}" fill="none" stroke="#{color}" stroke-width="#{width}" stroke-linecap="round"/>)
  end
  svg = ->(content) { <<~SVG
    <svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 512 512">
      #{content}
    </svg>
  SVG
  }
  paths.each_with_index do |(color, width, data), idx|
    outline = outlines[[width, data]] ||= begin
      command = ['xcrun', '--sdk', 'macosx', 'swift', File.join(__dir__, 'outline_icon.swift'), width, data]
      result = IO.popen(command, &:read).strip
      raise 'Could not expand Pulse stroke' unless $?.success? && result.end_with?('Z')
      result
    end
    name = idx == 0 ? 'Pulse' : 'Accent'
    File.write("#{path}/Assets/#{name}.svg", svg.call(%(<path fill="#{color}" d="#{outline}"/>)))
    layers << {'name'=>name, 'image-name'=>"#{name}.svg"}
  end
  icon = {
    'fill'=>{'linear-gradient'=>gradient},
    'groups'=>[{'layers'=>layers, 'name'=>'Sonara', 'shadow'=>{'kind'=>'neutral', 'opacity'=>0.35}, 'specular'=>true, 'translucency'=>{'enabled'=>true,'value'=>0.5}}],
    'supported-platforms'=>{'squares'=>'shared'}
  }
  File.write("#{path}/icon.json", JSON.pretty_generate(icon) + "\n")
  macos_exports(File.expand_path(path), index) if ARGV.include?('--macos')
  preview = "Assets.xcassets/PulsePreview#{index}.imageset"
  FileUtils.mkdir_p(preview)
  File.write("#{preview}/Preview.svg", svg.call(<<~SVG))
    <defs><linearGradient id="sky" x2="0" y2="1"><stop stop-color="#{colors.first}"/><stop offset="1" stop-color="#{colors.last}"/></linearGradient></defs>
    <rect width="512" height="512" fill="url(#sky)"/>
    <g transform="translate(256 256)">#{shapes.join}</g>
  SVG
  File.write("#{preview}/Contents.json", JSON.pretty_generate({
    'images'=>[{'filename'=>'Preview.svg','idiom'=>'universal'}],
    'info'=>{'author'=>'xcode','version'=>1},
    'properties'=>{'preserves-vector-representation'=>true}
  }) + "\n")
end

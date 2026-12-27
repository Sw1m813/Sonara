# Converts Sonara's Android vector drawables into Xcode Icon Composer resources.
require 'json'
require 'fileutils'

Dir.chdir(File.expand_path('../Runner', __dir__))
source = '../../android/app/src/main/res/drawable'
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
  shapes.each_with_index do |shape, idx|
    name = idx == 0 ? 'Pulse' : 'Accent'
    File.write("#{path}/Assets/#{name}.svg", svg.call(%(<g transform="translate(256 256)">#{shape}</g>)))
    layers << {'name'=>name, 'image-name'=>"#{name}.svg"}
  end
  icon = {
    'fill'=>{'linear-gradient'=>gradient},
    'groups'=>[{'layers'=>layers, 'name'=>'Sonara', 'shadow'=>{'kind'=>'neutral', 'opacity'=>0.35}, 'specular'=>true, 'translucency'=>{'enabled'=>true,'value'=>0.5}}],
    'supported-platforms'=>{'squares'=>['iOS']}
  }
  File.write("#{path}/icon.json", JSON.pretty_generate(icon) + "\n")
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

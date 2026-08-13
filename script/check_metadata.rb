# frozen_string_literal: true

# Discourse parses the comment block at the top of plugin.rb before it boots, with
# `attribute, *value = line[1..-1].split(":")` followed by `attribute.strip`. A
# comment line holding nothing but "#" splits to an empty array, so attribute is nil,
# `Plugin::Metadata.parse` raises NoMethodError, and Discourse fails to boot — the
# whole site, not just this plugin. Cost us a five minute outage on 2026-08-13.
#
# Run before pushing:  ruby script/check_metadata.rb

path = File.expand_path("../plugin.rb", __dir__)
problems = []

File.readlines(path).each_with_index do |raw, index|
  line = raw.strip
  next if line.empty?
  break unless line.start_with?("#") # metadata parsing stops at the first code line

  problems << (index + 1) if line == "#"
end

if problems.empty?
  puts "plugin.rb metadata block OK"
else
  warn "plugin.rb would crash Discourse at boot: bare '#' comment line(s) at #{problems.join(", ")}"
  warn "Give every comment line in the header block some text, or leave the line truly empty."
  exit 1
end

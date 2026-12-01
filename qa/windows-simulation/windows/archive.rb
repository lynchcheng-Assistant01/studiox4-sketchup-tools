# frozen_string_literal: true
# ZIP extraction for the four known RBZ archives.
require 'digest'
require 'fileutils'
require 'zlib'

module WindowsRBZ
  extend self
  EOCD = "PK\x05\x06".b
  ZIP_ENTRY = 0x02014b50
  ZIP_LOCAL = 0x04034b50

  def entries(archive)
    data = File.binread(archive)
    finish = data.rindex(EOCD)
    raise 'ZIP central directory footer missing' if !finish || finish + 22 > data.bytesize

    _, disk, start_disk, count_on_disk, count, directory_size, cursor, comment_size =
      data.byteslice(finish, 22).unpack('VvvvvVVv')
    unless disk.zero? && start_disk.zero? && count == count_on_disk &&
           cursor + directory_size == finish && finish + 22 + comment_size == data.bytesize
      raise 'Unsupported ZIP directory layout'
    end

    files = {}
    count.times do
      header = data.byteslice(cursor, 46)
      sig, _, _, flags, compression, _, _, crc, packed_size, file_size,
        name_size, extra, comment, _, _, _, offset = header.unpack('VvvvvvvVVVvvvvvVV')
      raise 'Invalid central entry' unless sig == ZIP_ENTRY && (flags & 1).zero?

      name = data.byteslice(cursor + 46, name_size).force_encoding(Encoding::UTF_8)
      cursor += 46 + name_size + extra + comment
      unless name.valid_encoding? && name.delete_suffix('/').split('/').all? { |component|
        component.match?(/\A[A-Za-z0-9_.-]+\z/) && component != '.' && component != '..'
      } && !name.start_with?('/') && !name.include?('//')
        raise "Unexpected archive path #{name.inspect}"
      end
      next if name.end_with?('/')

      local_sig, _, _, local_method, _, _, _, _, _, local_name_size, local_extra =
        data.byteslice(offset, 30).unpack('VvvvvvVVVvv')
      unless local_sig == ZIP_LOCAL && local_method == compression &&
             data.byteslice(offset + 30, local_name_size) == name.b
        raise "ZIP local entry differs for #{name}"
      end

      packed = data.byteslice(offset + 30 + local_name_size + local_extra, packed_size)
      output = case compression
               when 0 then packed
               when 8
                 zlib = Zlib::Inflate.new(-Zlib::MAX_WBITS)
                 begin
                   zlib.inflate(packed) + zlib.finish
                 ensure
                   zlib.close
                 end
               else raise "Unsupported ZIP compression #{compression}"
               end
      raise "Bad ZIP CRC or size for #{name}" unless output.bytesize == file_size && Zlib.crc32(output) == crc
      raise "Duplicate path #{name}" if files.keys.any? { |existing| existing.casecmp?(name) }

      files[name] = output
    end
    raise 'Inconsistent ZIP central directory length' unless cursor == finish

    files
  end

  def extract(product, root)
    file = product.fetch('archive')
    sha = Digest::SHA256.file(file).hexdigest
    raise "Unexpected archive SHA-256 #{sha}" unless sha == product.fetch('sha256')

    files = entries(file)
    file_hashes = files.transform_values { |bytes| Digest::SHA256.hexdigest(bytes) }
    raise "Archive directory differs: #{file}" unless file_hashes == product.fetch('files')

    files.each do |member, bytes|
      path = File.join(root, member)
      FileUtils.mkdir_p(File.dirname(path))
      File.binwrite(path, bytes)
      unless Digest::SHA256.file(path).hexdigest == file_hashes.fetch(member)
        raise "On-disk digest differs: #{path}"
      end
    end
    { archive: file, sha256: sha, files: file_hashes, unpacked_bytes: files.values.sum(&:bytesize) }
  end
end

/**************************************************************************/
/*  movie_writer_pngwav.cpp                                               */
/**************************************************************************/
/*                         This file is part of:                          */
/*                             GODOT ENGINE                               */
/*                        https://godotengine.org                         */
/**************************************************************************/
/* Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). */
/* Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.                  */
/*                                                                        */
/* Permission is hereby granted, free of charge, to any person obtaining  */
/* a copy of this software and associated documentation files (the        */
/* "Software"), to deal in the Software without restriction, including    */
/* without limitation the rights to use, copy, modify, merge, publish,    */
/* distribute, sublicense, and/or sell copies of the Software, and to     */
/* permit persons to whom the Software is furnished to do so, subject to  */
/* the following conditions:                                              */
/*                                                                        */
/* The above copyright notice and this permission notice shall be         */
/* included in all copies or substantial portions of the Software.        */
/*                                                                        */
/* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,        */
/* EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF     */
/* MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. */
/* IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY   */
/* CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,   */
/* TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE      */
/* SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.                 */
/**************************************************************************/

#include "movie_writer_pngwav.h"

#include "core/config/project_settings.h"
#include "core/io/dir_access.h"
#include "core/io/file_access.h"
#include "core/io/file_access_exclusive.h"

uint32_t MovieWriterPNGWAV::get_audio_mix_rate() const {
	return mix_rate;
}
AudioServer::SpeakerMode MovieWriterPNGWAV::get_audio_speaker_mode() const {
	return speaker_mode;
}

void MovieWriterPNGWAV::get_supported_extensions(List<String> *r_extensions) const {
	r_extensions->push_back("png");
	if (encode_exr_frame) {
		r_extensions->push_back("exr");
	}
}

bool MovieWriterPNGWAV::handles_file(const String &p_path) const {
	return p_path.has_extension("png") || uses_linear_hdr(p_path);
}

bool MovieWriterPNGWAV::uses_linear_hdr(const String &p_path) const {
	return encode_exr_frame && p_path.has_extension("exr");
}

String MovieWriterPNGWAV::zeros_str(uint32_t p_index) {
	char zeros[MAX_TRAILING_ZEROS + 1];
	for (uint32_t i = 0; i < MAX_TRAILING_ZEROS; i++) {
		uint32_t idx = MAX_TRAILING_ZEROS - i - 1;
		uint32_t digit = (p_index / uint32_t(Math::pow(double(10), double(idx)))) % 10;
		zeros[i] = '0' + digit;
	}
	zeros[MAX_TRAILING_ZEROS] = 0;
	return zeros;
}

Error MovieWriterPNGWAV::write_begin(const Size2i &p_movie_size, uint32_t p_fps, const String &p_base_path) {
	// Quick & Dirty PNGWAV Code based on - https://docs.microsoft.com/en-us/windows/win32/directshow/avi-riff-file-reference

	frame_count = 0;
	const bool exr = uses_linear_hdr(p_base_path);
	frame_extension = exr ? ".exr" : ".png";
	base_path = p_base_path.get_basename();
	if (base_path.is_relative_path()) {
		base_path = "res://" + base_path;
	}

	if (exr) {
		const Ref<DirAccess> dir = DirAccess::open(base_path.get_base_dir());
		ERR_FAIL_COND_V_MSG(dir.is_null(), ERR_CANT_OPEN, "Cannot open the OpenEXR output directory.");
		const String stem = base_path.get_file();
		ERR_FAIL_COND_V_MSG(stem.is_empty() || stem == "." || stem == "..", ERR_INVALID_PARAMETER, "Choose a name for the OpenEXR sequence.");

		// Refuse a previous flat sequence, including hidden or nonconsecutive
		// names. Compatibility with old recordings is a convenience check; it
		// is not the atomic guard for the new sequence.
		dir->set_include_hidden(true);
		PackedStringArray siblings = dir->get_files();
		siblings.append_array(dir->get_directories());
		for (const String &existing : siblings) {
			if (!existing.begins_with(stem) || !existing.has_extension("exr")) {
				continue;
			}
			const String number = existing.get_basename().trim_prefix(stem);
			const bool is_frame_number = number.length() == MAX_TRAILING_ZEROS && number.is_valid_int() &&
						!number.begins_with("+") && !number.begins_with("-");
			ERR_FAIL_COND_V_MSG(number.is_empty() || is_frame_number,
					ERR_ALREADY_EXISTS, "OpenEXR movie frames already exist. Choose a new output name.");
		}

		// mkdir (not make_dir_recursive) is an atomic claim of a new output
		// directory. Another recorder must never share it. The WAV no longer
		// collides with a PNG sequence beside this directory.
		const String directory = base_path + ".frames";
		const Error create_error = dir->make_dir(stem + ".frames");
		ERR_FAIL_COND_V_MSG(create_error != OK, create_error,
				"Cannot create a fresh OpenEXR sequence directory: " + directory);
		base_path = directory.path_join(stem);
		set_movie_output_location(directory);
	} else {
		// Remove pre-existing legacy PNG frames before writing anew.
		uint32_t idx = 0;
		Ref<DirAccess> d = DirAccess::open(base_path.get_base_dir());
		ERR_FAIL_COND_V(d.is_null(), FAILED);

		String file = base_path.get_file();
		if (d->file_exists(file + ".wav")) {
			// Pre-directory EXR takes used this very same WAV name. Protect
			// them before touching legacy PNG frames or opening that WAV.
			d->set_include_hidden(true);
			const bool case_sensitive = d->is_case_sensitive(d->get_current_dir());
			const String stem = case_sensitive ? file : file.to_lower();
			for (const String &existing : d->get_files()) {
				const String name = case_sensitive ? existing : existing.to_lower();
				if (!name.begins_with(stem) || !name.has_extension("exr")) {
					continue;
				}
				const String number = name.get_basename().trim_prefix(stem);
				if (number.length() != MAX_TRAILING_ZEROS || !number.is_valid_int() ||
						number.begins_with("+") || number.begins_with("-")) {
					continue;
				}
				const Ref<FileAccess> frame = FileAccess::open(base_path.get_base_dir().path_join(existing), FileAccess::READ | FileAccess::SKIP_PACK);
				// An unreadable matching frame is not grounds to discard audio.
				constexpr uint32_t EXR_MAGIC = 20000630;
				ERR_FAIL_COND_V_MSG(frame.is_null() || (frame->get_length() >= 4 && frame->get_32() == EXR_MAGIC), ERR_ALREADY_EXISTS,
						"This WAV may belong to an existing flat OpenEXR take. Choose a new PNG output name.");
			}
		}

		while (true) {
			String path = file + zeros_str(idx) + ".png";
			if (d->remove(path) != OK) {
				break;
			}
		}
	}

	Error file_error = OK;
	const int audio_mode = FileAccess::WRITE_READ | (exr ? FileAccessInternal::CREATE_EXCLUSIVE : 0);
	f_wav = FileAccess::open(base_path + ".wav", audio_mode, &file_error);
	ERR_FAIL_COND_V_MSG(f_wav.is_null(), file_error,
			"Cannot create movie audio: " + base_path + ".wav" + (exr ? ". Use a new output name to record again." : "."));

	fps = p_fps;

	f_wav->store_buffer((const uint8_t *)"RIFF", 4);
	int total_size = 4 /* WAVE */ + 8 /* fmt+size */ + 16 /* format */ + 8 /* data+size */;
	f_wav->store_32(total_size); //will store final later
	f_wav->store_buffer((const uint8_t *)"WAVE", 4);

	/* FORMAT CHUNK */

	f_wav->store_buffer((const uint8_t *)"fmt ", 4);

	uint32_t channels = 2;
	switch (speaker_mode) {
		case AudioServer::SPEAKER_MODE_STEREO:
			channels = 2;
			break;
		case AudioServer::SPEAKER_SURROUND_31:
			channels = 4;
			break;
		case AudioServer::SPEAKER_SURROUND_51:
			channels = 6;
			break;
		case AudioServer::SPEAKER_SURROUND_71:
			channels = 8;
			break;
	}

	f_wav->store_32(16); //standard format, no extra fields
	f_wav->store_16(1); // compression code, standard PCM
	f_wav->store_16(channels); //CHANNELS: 2

	f_wav->store_32(mix_rate);

	/* useless stuff the format asks for */

	int bits_per_sample = 32;
	int blockalign = bits_per_sample / 8 * channels;
	int bytes_per_sec = mix_rate * blockalign;

	audio_block_size = (mix_rate / fps) * blockalign;

	f_wav->store_32(bytes_per_sec);
	f_wav->store_16(blockalign); // block align (unused)
	f_wav->store_16(bits_per_sample);

	/* DATA CHUNK */

	f_wav->store_buffer((const uint8_t *)"data", 4);

	f_wav->store_32(0); //data size... wooh
	wav_data_size_pos = f_wav->get_position();
	if (exr) {
		f_wav->flush();
		const bool valid_header = wav_data_size_pos == 44 && f_wav->get_length() == wav_data_size_pos;
		if (!valid_header) {
			f_wav.unref();
			ERR_FAIL_V_MSG(ERR_FILE_CANT_WRITE, "Movie Maker could not write the WAV header. Use a new output name to record again.");
		}
	}

	return OK;
}

Error MovieWriterPNGWAV::write_frame(const Ref<Image> &p_image, const int32_t *p_audio_data) {
	ERR_FAIL_COND_V(f_wav.is_null(), ERR_UNCONFIGURED);

	const bool exr = frame_extension == ".exr";
	Vector<uint8_t> frame_buffer;
	if (exr) {
		const Image::Format format = p_image->get_format();
		ERR_FAIL_COND_V_MSG(format != Image::FORMAT_RGBF && format != Image::FORMAT_RGBAF &&
						format != Image::FORMAT_RGBH && format != Image::FORMAT_RGBAH,
				ERR_UNAVAILABLE, "OpenEXR Movie Maker requires floating-point color readback from the renderer.");
		ERR_FAIL_NULL_V(encode_exr_frame, ERR_UNAVAILABLE);
		frame_buffer = encode_exr_frame(p_image, fps);
	} else {
		frame_buffer = p_image->save_png_to_buffer();
	}
	ERR_FAIL_COND_V_MSG(frame_buffer.is_empty(), ERR_FILE_CANT_WRITE, "Movie Maker failed to encode an image.");
	if (exr) {
		// Commit one WAV block before opening the matching image. If an
		// image cannot be completed, write_end rolls back just our own WAV.
		const uint64_t audio_end = wav_data_size_pos + (uint64_t(frame_count) + 1) * audio_block_size;
		ERR_FAIL_COND_V_MSG(audio_end - 8 > UINT32_MAX, ERR_OUT_OF_MEMORY,
				"OpenEXR Movie Maker cannot exceed the WAV RIFF 4 GiB limit.");
		const bool wrote = f_wav->store_buffer((const uint8_t *)p_audio_data, audio_block_size);
		f_wav->flush();
		ERR_FAIL_COND_V_MSG(!wrote || f_wav->get_length() != audio_end, ERR_FILE_CANT_WRITE,
				"Cannot write a complete movie audio block.");
	}

	const String frame_path = base_path + zeros_str(frame_count) + frame_extension;
	Error file_error = OK;
	const int frame_mode = FileAccess::WRITE | (exr ? FileAccessInternal::CREATE_EXCLUSIVE : 0);
	Ref<FileAccess> fi = FileAccess::open(frame_path, frame_mode, &file_error);
	ERR_FAIL_COND_V_MSG(fi.is_null(), file_error, "Cannot create movie frame: " + frame_path);
	const bool wrote_frame = fi->store_buffer(frame_buffer);
	if (exr) {
		// A buffered write can report success before a device refuses the
		// tail at flush/close time. Validate the backing file, not just fwrite.
		fi->flush();
		ERR_FAIL_COND_V_MSG(!wrote_frame || fi->get_length() != uint64_t(frame_buffer.size()), ERR_FILE_CANT_WRITE,
				"Cannot write a complete OpenEXR movie frame: " + frame_path);
	} else {
		ERR_FAIL_COND_V_MSG(!wrote_frame, ERR_FILE_CANT_WRITE, "Cannot write movie frame: " + frame_path);
		ERR_FAIL_COND_V_MSG(!f_wav->store_buffer((const uint8_t *)p_audio_data, audio_block_size), ERR_FILE_CANT_WRITE, "Cannot write movie audio.");
	}

	frame_count++;

	return OK;
}

void MovieWriterPNGWAV::write_end() {
	if (f_wav.is_null()) {
		return;
	}
	if (frame_extension != ".exr") {
		const uint32_t datasize = f_wav->get_position() - wav_data_size_pos;
		f_wav->seek(4);
		f_wav->store_32(36 + datasize);
		f_wav->seek(0x28);
		f_wav->store_32(datasize);
		f_wav.unref();
		return;
	}

	// Do not reopen, truncate by name, or delete anything. This handle is
	// the WAV created exclusively by this take. Retain the longest prefix
	// composed of synchronized frame / audio pairs.
	f_wav->flush();
	const uint32_t paired_bytes = uint64_t(frame_count) * audio_block_size;
	const uint64_t expected_length = wav_data_size_pos + paired_bytes;
	const uint64_t actual_length = f_wav->get_length();
	bool valid = actual_length >= expected_length &&
			(actual_length == expected_length || f_wav->resize(expected_length) == OK);
	if (valid) {
		f_wav->seek(4);
		const bool riff_size_written = f_wav->store_32(36 + paired_bytes);
		f_wav->seek(0x28);
		const bool data_size_written = f_wav->store_32(paired_bytes);
		f_wav->flush();
		f_wav->seek(4);
		const uint32_t riff_size = f_wav->get_32();
		f_wav->seek(0x28);
		const uint32_t data_size = f_wav->get_32();
		valid = riff_size_written && data_size_written && riff_size == 36 + paired_bytes &&
				data_size == paired_bytes && f_wav->get_length() == expected_length;
	}
	f_wav.unref();
	if (!valid) {
		mark_recording_failed();
		ERR_PRINT("Could not finalize the OpenEXR take's WAV. Do not treat the incomplete take as synchronized.");
	}

	if (has_recording_failed()) {
		const String message = vformat("Incomplete take. Completed image frames: %d.\n%s\n"
										  "Do not import trailing images after the completed frame count.\n"
										  "Choose a new output name to record again.\n",
				frame_count,
				valid ? "The WAV contains audio for only those completed frames." :
						"The WAV could not be finalized; do not use it as synchronized audio.");
		const Ref<FileAccess> note = FileAccess::open(base_path.get_base_dir().path_join("INCOMPLETE.txt"), FileAccess::WRITE | FileAccessInternal::CREATE_EXCLUSIVE);
		if (note.is_valid()) {
			note->store_string(message);
		}
	}
}

MovieWriterPNGWAV::MovieWriterPNGWAV() {
	mix_rate = GLOBAL_GET("editor/movie_writer/mix_rate");
	speaker_mode = AudioServer::SpeakerMode(int(GLOBAL_GET("editor/movie_writer/speaker_mode")));
}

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

	return OK;
}

Error MovieWriterPNGWAV::write_frame(const Ref<Image> &p_image, const int32_t *p_audio_data) {
	ERR_FAIL_COND_V(f_wav.is_null(), ERR_UNCONFIGURED);

	Vector<uint8_t> frame_buffer;
	if (frame_extension == ".exr") {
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
	const String frame_path = base_path + zeros_str(frame_count) + frame_extension;
	Error file_error = OK;
	const int frame_mode = FileAccess::WRITE | (frame_extension == ".exr" ? FileAccessInternal::CREATE_EXCLUSIVE : 0);
	Ref<FileAccess> fi = FileAccess::open(frame_path, frame_mode, &file_error);
	ERR_FAIL_COND_V_MSG(fi.is_null(), file_error, "Cannot create movie frame: " + frame_path);
	ERR_FAIL_COND_V_MSG(!fi->store_buffer(frame_buffer), ERR_FILE_CANT_WRITE, "Cannot write movie frame: " + frame_path);
	ERR_FAIL_COND_V_MSG(!f_wav->store_buffer((const uint8_t *)p_audio_data, audio_block_size), ERR_FILE_CANT_WRITE, "Cannot write movie audio.");

	frame_count++;

	return OK;
}

void MovieWriterPNGWAV::write_end() {
	if (f_wav.is_valid()) {
		uint32_t total_size = 4 /* WAVE */ + 8 /* fmt+size */ + 16 /* format */ + 8 /* data+size */;
		uint32_t datasize = f_wav->get_position() - wav_data_size_pos;
		f_wav->seek(4);
		f_wav->store_32(total_size + datasize);
		f_wav->seek(0x28);
		f_wav->store_32(datasize);
		f_wav.unref();
	}
}

MovieWriterPNGWAV::MovieWriterPNGWAV() {
	mix_rate = GLOBAL_GET("editor/movie_writer/mix_rate");
	speaker_mode = AudioServer::SpeakerMode(int(GLOBAL_GET("editor/movie_writer/speaker_mode")));
}

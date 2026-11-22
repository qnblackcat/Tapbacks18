#import "ETGzip.h"
#import <zlib.h>

NSData *ETGunzip(NSData *data) {
	if (data.length < 2 || ((const uint8_t *)data.bytes)[0] != 0x1f || ((const uint8_t *)data.bytes)[1] != 0x8b) return nil;
	z_stream s = {0};
	s.next_in = (Bytef *)data.bytes;
	s.avail_in = (uInt)data.length;
	if (inflateInit2(&s, 16 + MAX_WBITS) != Z_OK) return nil;
	NSMutableData *out = [NSMutableData dataWithLength:data.length * 4 + 1024];
	int ret;
	do {
		if (s.total_out >= out.length) [out increaseLengthBy:out.length];
		s.next_out = (Bytef *)out.mutableBytes + s.total_out;
		s.avail_out = (uInt)(out.length - s.total_out);
		ret = inflate(&s, Z_NO_FLUSH);
	} while (ret == Z_OK);
	inflateEnd(&s);
	if (ret != Z_STREAM_END) return nil;
	out.length = s.total_out;
	return out;
}

NSData *ETGzip(NSData *data) {
	z_stream s = {0};
	if (deflateInit2(&s, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 16 + MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK) return nil;
	NSMutableData *out = [NSMutableData dataWithLength:deflateBound(&s, (uLong)data.length) + 32];
	s.next_in = (Bytef *)data.bytes;
	s.avail_in = (uInt)data.length;
	s.next_out = (Bytef *)out.mutableBytes;
	s.avail_out = (uInt)out.length;
	int ret = deflate(&s, Z_FINISH);
	deflateEnd(&s);
	if (ret != Z_STREAM_END) return nil;
	out.length = s.total_out;
	return out;
}

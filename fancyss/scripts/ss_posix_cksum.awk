# POSIX cksum over shell string bytes, including the little-endian length.
# LC_ALL=C gives a byte per character. The caller appends one record terminator.
function xor32(a,b,    value,place) {
	value=0; place=1
	while (a && b) {
		value+=place*nibble[a%16,b%16]
		a=int(a/16); b=int(b/16); place*=16
	}
	return value+(a+b)*place
}
function feed(byte,    hi) {
	hi=xor32(int(crc/16777216),byte)
	crc=xor32((crc%16777216)*256,table[hi])
}
BEGIN {
	for (i=0;i<16;i++) for (j=0;j<16;j++) {
		x=0
		for (bit=1;bit<=8;bit*=2)
			if (int(i/bit)%2 != int(j/bit)%2) x+=bit
		nibble[i,j]=x
	}
	for (i=0;i<256;i++) {
		ord[sprintf("%c",i)]=i
		x=i*16777216
		for (j=0;j<8;j++) {
			high=(x>=2147483648); x=(x%2147483648)*2
			if (high) x=xor32(x,79764919)
		}
		table[i]=x
	}
}
{
	if (NR>1) {feed(10); size++}
	size+=length($0)
	for (i=1;i<=length($0);i++) feed(ord[substr($0,i,1)])
}
END {
	while (size>0) {feed(size%256); size=int(size/256)}
	crc=4294967295-crc
	printf "%04x%04x",int(crc/65536),crc%65536
}

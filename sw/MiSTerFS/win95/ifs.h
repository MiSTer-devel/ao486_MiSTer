/*
 * The parts of the Windows 95 virtual machine manager (VMM) and Installable
 * File System manager (IFSMGR) that MFSLFN.VXD uses. Names follow Microsoft's
 * Windows 95 DDK, which documents them.
 */

typedef unsigned char      u8;
typedef unsigned short     u16;
typedef unsigned int       u32;
typedef unsigned long long u64;
typedef signed int         s32;

/* ---- services ---------------------------------------------------------- */

/*
 * A service is reached through INT 20h followed by its number, which the VMM
 * replaces by a call at the first use. With bit 15 set it becomes a jump, so
 * these small functions hand their caller's arguments over as they are.
 */
#define VXD_STR2(x) #x
#define VXD_STR(x)  VXD_STR2(x)
#define VXD_FUNCTION(type, name, number, args) \
	asm(".text\n" #name ":\n\tint $0x20\n\t.long " VXD_STR(number) " + 0x8000\n"); \
	type name args
#define VXD_CALL(number) "int $0x20\n\t.long " VXD_STR(number) "\n\t"

#define VMM_Release_Time_Slice      0x10038
#define VMM_Get_System_Time         0x1003F
#define VMM_MapPhysToLinear         0x1006C
#define VMM_Begin_Nest_V86_Exec     0x10082
#define VMM_Exec_Int                0x10084
#define VMM_End_Nest_Exec           0x10086
#define VMM_Save_Client_State       0x1008D
#define VMM_Restore_Client_State    0x1008E
#define VMM_CreateMutex             0x10101
#define VMM_EnterMutex              0x1012E
#define VMM_LeaveMutex              0x1012F

#define IFSMGR_Get_Version          0x400000
#define IFSMGR_RegisterNet          0x400002
#define IFSMGR_GetHeap              0x40000D
#define IFSMGR_RetHeap              0x40000E
#define IFSMGR_InitUseAdd           0x40002C
#define IFSMGR_DosToWin32Time       0x400039
#define IFSMGR_UniToBCS             0x400040
#define IFSMGR_BCSToUni             0x400042

#define BLOCK_SVC_INTS      1
#define BLOCK_ENABLE_INTS   4

#define IFSMGRVERSION       0x22

/* ---- messages to the control procedure --------------------------------- */

#define Device_Init         1
#define Init_Complete       2
#define System_Exit         5
#define Sys_Critical_Exit   6

/* ---- device description ------------------------------------------------- */

struct vxd_desc {
	u32 next;
	u16 sdk_version, device;
	u8  major, minor;
	u16 flags;
	char name[8];
	u32 init_order;
	void (*control)(void);
	u32 v86_api, pm_api, v86_cs_ip, pm_cs_ip;
	u32 reference, service_table, service_count, win32_table;
	char prev[4];
	u32 size;
	char reserved[12];
};

/* ---- file system requests ----------------------------------------------- */

/* A path: total length in bytes (without the final 0), offset of the last
 * name, then the names, each one after its length (which counts itself). */
typedef u16 parsed_path;

struct hndlfunc;

struct ioreq {
	union { u32 length, attr; };    /* 00 */
	u8  flags;          /* 04 */
	u8  user;           /* 05 */
	u16 sfn;            /* 06 */
	u32 pid;            /* 08 */
	parsed_path *path;  /* 0C */
	union {             /* 10 */
		const void *vfunc;
		struct hndlfunc *hfunc;
		parsed_path *path2;
	};
	void *data;         /* 14 */
	u16 options;        /* 18 */
	u16 error;          /* 1A */
	u32 rh;             /* 1C resource handle */
	u32 fh;             /* 20 file handle */
	union { u32 pos, size; };       /* 24 */
	union {             /* 28 */
		u32 dostime;
		u32 numfree;
		const u16 *name;    /* last name, in the case the program gave it */
	};
	u32 aux3;           /* 2C */
	u32 pev;            /* 30 */
	u32 fsd[16];        /* 34 */
};

typedef int fsd_function(struct ioreq *);

struct volfunc {
	u16 version;
	u8  revision, count;
	fsd_function *delete, *dir, *attributes, *flush, *diskinfo, *open, *rename,
	             *search, *query, *disconnect, *pipe, *ioctl16, *diskparms, *findopen, *dasd;
};

struct hndlmisc {
	u16 version;
	u8  revision, count;
	fsd_function *seek, *close, *commit, *lock, *times, *pipe, *info, *enumerate;
};

struct hndlfunc {
	fsd_function *read, *write;
	const struct hndlmisc *misc;
};

#define IFS_VERSION         0x030A
#define IFS_REVISION        0x10

/* path flags, next to the attributes */
#define FILE_FLAG_WILDCARDS 0x80000000
#define FILE_FLAG_KEEP_CASE 0x10000000
#define FILE_FLAG_IS_LFN    0x04000000

#define ATTR_LABEL          0x08

#define CLOSE_FINAL         2
#define FILE_END            2
#define RESTYPE_WILD        0
#define RESTYPE_DISK        1
#define CONNECT_DEEPER      0x01    /* names may follow the server and the share */
#define CONNECT_KNOWN_ONLY  0x10    /* only if the connection exists */

#define FS_CASE_IS_PRESERVED        0x0002
#define FS_VOL_SUPPORTS_LONG_NAMES  0x4000

struct use_info {           /* use_info_2 */
	char local[9];
	u8   pad;
	const char *remote;
	const char *password;
	u16  status, type, refcount, usecount, res_type, flags;
	u8   rest[0x34 - 0x1E];
} __attribute__((packed));

struct find_data {          /* _WIN32_FIND_DATA, in Unicode */
	u32 attributes;
	u64 created, accessed, written;
	u32 size_high, size_low;
	u32 reserved[2];
	u16 name[260];
	u16 alias[14];
} __attribute__((packed));

struct file_info {          /* _BY_HANDLE_FILE_INFORMATION */
	u32 attributes;
	u64 created, accessed, written;
	u32 serial;
	u32 size_high, size_low;
	u32 links;
	u32 index_high, index_low;
} __attribute__((packed));

struct srch_entry {         /* the DOS search block */
	u8  drive;
	u8  pattern[11];
	u8  include;
	u16 key, index;         /* left to us */
	u16 net;                /* left to us, not used */
	u16 ifsmgr;
	u8  found;              /* attributes */
	u16 time, date;
	u32 bytes;
	char name[13];
} __attribute__((packed));

/* DOS error codes */
#define ERROR_INVALID_FUNCTION  0x01
#define ERROR_FILE_NOT_FOUND    0x02
#define ERROR_PATH_NOT_FOUND    0x03
#define ERROR_ACCESS_DENIED     0x05
#define ERROR_NOT_ENOUGH_MEMORY 0x08
#define ERROR_NO_MORE_FILES     0x12
#define ERROR_NOT_READY         0x15
#define ERROR_SEEK              0x19
#define ERROR_BAD_NETPATH       0x35
#define ERROR_BAD_DEV_TYPE      0x42
#define ERROR_INVALID_PARAMETER 0x57
#define ERROR_NOT_CONNECTED     0x8CA

#if canImport(SQLite3)
import Foundation
import SQLite3

extension AppClipCodeColors {
    /// Custom colours. Apple picks the third colour from `ref_colors.bin` (an 84 MB SQLite
    /// database shipped inside AppClipCodeGenerator.app at
    /// `Contents/Resources/remote/appclipcode_generator_reference_colors/ref_colors.bin`),
    /// keyed by both colours quantized to RGB444. That file is not bundled here; pass its path.
    ///
    /// Reconstructed from disassembly only. Apple's CLI asserts on custom colours on the
    /// machine this was developed on, so no output was compared.
    public init(foreground: RGBColor, background: RGBColor, referenceDatabase: URL) throws(AppClipCodeError) {
        var db: OpaquePointer?
        let uri = "file:\(referenceDatabase.path)?mode=ro"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            sqlite3_close(db)
            throw .unsupportedColorPair
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT ThirdColor FROM ColorAssignment WHERE FirstColor = ? AND SecondColor = ?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw .unsupportedColorPair }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(foreground.rgb444))
        sqlite3_bind_int(stmt, 2, Int32(background.rgb444))
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw .unsupportedColorPair }
        let v = UInt32(sqlite3_column_int(stmt, 0))
        let third = RGBColor(((v >> 8) & 15) * 17 << 16 | ((v >> 4) & 15) * 17 << 8 | (v & 15) * 17)
        self.init(foreground: foreground, background: background, third: third)
    }
}
#endif

/**
 * Jest tests for nexoraQrLib.qrSvgPath (Nexora Pay QR codes, plan story PAY-QR).
 */
import qrcode, { qrSvgPath } from 'c/nexoraQrLib';

describe('c/nexoraQrLib', () => {
    it('draws a QR code as one SVG path with a quiet zone', () => {
        const { size, path } = qrSvgPath('nexorapay://pay?id=NXPAY-H9S6GZ5A', 'H');
        const modules = qrcode(0, 'H');
        modules.addData('nexorapay://pay?id=NXPAY-H9S6GZ5A');
        modules.make();
        expect(size).toBe(modules.getModuleCount() + 8);
        // the top-left finder pattern starts at the quiet-zone corner (4, 4)
        expect(path.startsWith('M4 4h1v1h-1z')).toBe(true);
        expect(path).toMatch(/^(M\d+ \d+h1v1h-1z)+$/);
    });

    it('gives the same drawing for the same text, and a different one for other text', () => {
        expect(qrSvgPath('NXPAY-AAAAAAAA').path).toBe(qrSvgPath('NXPAY-AAAAAAAA').path);
        expect(qrSvgPath('NXPAY-AAAAAAAA').path).not.toBe(qrSvgPath('NXPAY-BBBBBBBB').path);
    });

    it('treats an empty value as empty text', () => {
        expect(qrSvgPath(undefined).size).toBeGreaterThan(20);
    });
});

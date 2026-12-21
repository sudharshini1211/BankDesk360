// nexoraStatementPdf: formatting helpers and the PDF drawing, with a fake jsPDF that records what is drawn
import { formatAmount, formatDate, pdfText, buildStatementPdf, loadJsPdf } from 'c/nexoraStatementPdf';
import { loadScript } from 'lightning/platformResourceLoader';

jest.mock('lightning/platformResourceLoader', () => ({ loadScript: jest.fn() }), { virtual: true });

/** A tiny stand-in for jsPDF: remembers the options, the texts and the pages. */
function makeFakeJsPdf() {
    const created = [];
    class FakeJsPdf {
        constructor(options) {
            this.options = options;
            this.texts = [];
            this.pages = 1;
            created.push(this);
        }
        text(value) { this.texts.push([].concat(value).join(' ')); }
        splitTextToSize(value) { return [String(value)]; }
        getNumberOfPages() { return this.pages; }
        addPage() { this.pages += 1; }
        output() { return new Blob(['%PDF-fake']); }
    }
    ['setProperties', 'setFillColor', 'setDrawColor', 'setTextColor', 'setFont', 'setFontSize', 'rect', 'roundedRect', 'line', 'setPage']
        .forEach((name) => { FakeJsPdf.prototype[name] = function noop() {}; });
    return { FakeJsPdf, created };
}

const statement = (lineCount) => ({
    bankName: 'Nexora Bank', branch: 'Nexora Digital Branch, Chennai (demo)', helpline: '1800-000-0000',
    supportEmail: 'support@nexorabank.example', website: 'https://your-site.my.site.com/nexorabank/',
    customerName: 'Priya Sharma', address: '12 Lake View Road, Chennai', email: 'priya.customer@nexorabank.example',
    maskedMobile: '••••••0001', accountName: 'Nexora Savings Account', accountType: 'Savings',
    maskedAccountNumber: '•••• •••• •••• 0012', fromDate: '2026-11-01', toDate: '2026-11-30', generatedOn: '2026-12-10T00:00:00Z',
    openingBalance: 1000, totalCredits: 5000, totalDebits: 500, closingBalance: 5500, isTruncated: false,
    password: '19960001', fileName: 'x.pdf',
    lines: Array.from({ length: lineCount }, (_, i) => ({
        valueDate: '2026-11-02', description: 'Electricity bill ' + i, reference: 'NXB-0000000' + i, debit: 300, credit: null, balance: 700
    }))
});

describe('c-nexora-statement-pdf', () => {
    it('formats amounts the Indian way, dates as 12 Apr 2026, and keeps text printable', () => {
        expect(formatAmount(125000)).toBe('1,25,000.00');
        expect(formatAmount(null)).toBe('');
        expect(formatDate('2026-04-12')).toBe('12 Apr 2026');
        expect(formatDate(null)).toBe('');
        expect(pdfText('•••• 1234')).toBe('XXXX 1234');
        expect(pdfText('₹500 – fee')).toBe('Rs.500 - fee');
        expect(pdfText(undefined)).toBe('');
    });

    it('protects the PDF with the password from Apex and draws bank, customer and summary', () => {
        const { FakeJsPdf, created } = makeFakeJsPdf();
        const blob = buildStatementPdf(FakeJsPdf, statement(2));
        expect(blob).toBeInstanceOf(Blob);
        const doc = created[0];
        expect(doc.options.encryption.userPassword).toBe('19960001');
        expect(doc.options.encryption.ownerPassword).toMatch(/^[0-9a-f]{24}$/);
        expect(doc.options.encryption.userPermissions).toEqual(['print']);
        const all = doc.texts.join('\n');
        expect(all).toContain('NEXORA BANK');
        expect(all).toContain('Priya Sharma');
        expect(all).toContain('XXXX XXXX XXXX 0012');   // masked, printable
        expect(all).toContain('Rs. 5,500.00');          // closing balance
        expect(all).toContain('Electricity bill 1');
        expect(all).toContain('Page 1 of 1');
        expect(all).toContain('never asks for your password or OTP');
        expect(all).not.toContain('•');
    });

    it('starts new pages for long statements and says when there are no transactions', () => {
        const { FakeJsPdf, created } = makeFakeJsPdf();
        buildStatementPdf(FakeJsPdf, statement(80));
        expect(created[0].pages).toBeGreaterThan(1);

        buildStatementPdf(FakeJsPdf, statement(0));
        expect(created[1].texts.join('\n')).toContain('No transactions in this period.');
    });

    it('mentions when the list was cut at the row limit', () => {
        const { FakeJsPdf, created } = makeFakeJsPdf();
        buildStatementPdf(FakeJsPdf, { ...statement(3), isTruncated: true });
        expect(created[0].texts.join('\n')).toContain('Only the first 3 transactions are shown');
    });

    it('loads jsPDF once and lets a failed load be tried again', async () => {
        window.jspdf = { jsPDF: function RealOne() {} };
        loadScript.mockRejectedValueOnce(new Error('offline'));
        await expect(loadJsPdf({})).rejects.toThrow('offline');
        loadScript.mockResolvedValue();
        const first = await loadJsPdf({});
        const second = await loadJsPdf({});
        expect(first).toBe(window.jspdf.jsPDF);
        expect(second).toBe(first);
        expect(loadScript).toHaveBeenCalledTimes(2);
    });
});

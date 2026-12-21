// nexoraStatementPdf - draws the Nexora Bank account statement as a password-protected PDF in the browser.
//
// Why in the browser? Salesforce can make PDFs, but it cannot put a password on them. jsPDF (MIT licence,
// static resource NexoraJsPdf) can. Apex (StatementService) sends the data and the password; this file
// only draws it. Nothing is saved in Salesforce.
//
// How to use (requestCatalog does this):
//   const JsPdf = await loadJsPdf(this);                 // loads the library once
//   const blob = buildStatementPdf(JsPdf, statement);    // statement = StatementService.getStatement(...)
//
// Page layout (A4, points):  navy bank band + bank details  ->  customer / account boxes  ->  summary  ->
//                            transactions table (repeats its header on every page)  ->  footer on every page.
// The built-in PDF fonts have no rupee sign or bullet, so amounts print as "Rs. 1,25,000.00" and masks as "X".
import { loadScript } from 'lightning/platformResourceLoader';
import JSPDF_URL from '@salesforce/resourceUrl/NexoraJsPdf';

// Brand colours from Nexora design rules, as [red, green, blue] for jsPDF
const NAVY = [10, 37, 64];
const TEAL = [0, 166, 166];
const TEAL_DARK = [0, 124, 124];
const INK = [31, 41, 55];
const SLATE = [107, 114, 128];
const MIST = [244, 246, 249];
const BORDER = [229, 231, 235];

const PAGE_WIDTH = 595;
const PAGE_HEIGHT = 842;
const MARGIN = 40;
const FOOTER_TOP = PAGE_HEIGHT - 70;   // the table stops above this line

// Table columns: x position and width (points); the numbers are right-aligned
const COLUMNS = [
    { key: 'date', label: 'Date', x: MARGIN, width: 62 },
    { key: 'description', label: 'Description', x: MARGIN + 62, width: 168 },
    { key: 'reference', label: 'Reference', x: MARGIN + 230, width: 70 },
    { key: 'debit', label: 'Debit (Rs.)', x: MARGIN + 300, width: 70, right: true },
    { key: 'credit', label: 'Credit (Rs.)', x: MARGIN + 370, width: 70, right: true },
    { key: 'balance', label: 'Balance (Rs.)', x: MARGIN + 440, width: 75, right: true }
];

let loadingPromise;

/** Loads jsPDF once and returns its jsPDF class. */
export function loadJsPdf(component) {
    if (!loadingPromise) {
        loadingPromise = loadScript(component, JSPDF_URL)
            .then(() => window.jspdf.jsPDF)
            .catch((error) => {
                loadingPromise = undefined; // allow a retry
                throw error;
            });
    }
    return loadingPromise;
}

/** 125000 -> "1,25,000.00" (Indian digit grouping, no currency sign). Empty for null. */
export function formatAmount(value) {
    if (value === null || value === undefined || value === '') {
        return '';
    }
    return new Intl.NumberFormat('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(Number(value) || 0);
}

/** "2026-04-12" (or a Date) -> "12 Apr 2026". */
export function formatDate(value) {
    if (!value) {
        return '';
    }
    const date = typeof value === 'string' ? new Date(value.length === 10 ? value + 'T00:00:00' : value) : value;
    return date.toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' });
}

/** Keep text printable in the built-in PDF font: bullets become X, other unknown signs a space. */
export function pdfText(value) {
    return String(value === null || value === undefined ? '' : value)
        .replace(/•/g, 'X')
        .replace(/₹/g, 'Rs.')
        .replace(/[–—]/g, '-')
        .replace(/[^\x20-\x7E]/g, ' ');
}

/** A random owner password (lets the bank's own tools change permissions; customers never need it). */
function ownerPassword() {
    const bytes = new Uint8Array(12);
    window.crypto.getRandomValues(bytes);
    return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

/** Builds the PDF and returns it as a Blob. JsPdf is the class from loadJsPdf. */
export function buildStatementPdf(JsPdf, statement) {
    const doc = new JsPdf({
        unit: 'pt',
        format: 'a4',
        encryption: { userPassword: statement.password, ownerPassword: ownerPassword(), userPermissions: ['print'] }
    });
    doc.setProperties({ title: 'Nexora Bank account statement', author: 'Nexora Bank (demo)', creator: 'Nexora Net Banking' });

    let y = drawBankHeader(doc, statement);
    y = drawCustomerAndAccount(doc, statement, y);
    y = drawSummary(doc, statement, y);
    drawTransactions(doc, statement, y);
    drawFooters(doc, statement);
    return doc.output('blob');
}

// ---------------------------------------------------------------- page parts

/** Navy band with the wordmark, then the bank's details. Returns the next free y. */
function drawBankHeader(doc, statement) {
    doc.setFillColor(...NAVY);
    doc.rect(0, 0, PAGE_WIDTH, 64, 'F');
    doc.setFillColor(...TEAL);
    doc.rect(0, 64, PAGE_WIDTH, 3, 'F');

    doc.setTextColor(255, 255, 255);
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(20);
    doc.text('NEXORA BANK', MARGIN, 40);
    doc.setFont('helvetica', 'normal');
    doc.setFontSize(11);
    doc.text('Account statement', PAGE_WIDTH - MARGIN, 32, { align: 'right' });
    doc.setFontSize(8);
    doc.text('Generated ' + pdfText(new Date(statement.generatedOn || Date.now()).toLocaleString('en-GB')), PAGE_WIDTH - MARGIN, 46, { align: 'right' });

    doc.setTextColor(...SLATE);
    doc.setFontSize(8);
    doc.text(pdfText(statement.branch), MARGIN, 84);
    doc.text(pdfText('Helpline ' + statement.helpline + '  |  ' + statement.supportEmail + '  |  ' + statement.website), MARGIN, 96);
    return 116;
}

/** Two boxes: who the customer is (left) and which account and period (right). */
function drawCustomerAndAccount(doc, statement, top) {
    const boxWidth = (PAGE_WIDTH - MARGIN * 2 - 12) / 2;
    const left = [
        ['Customer', statement.customerName],
        ['Address', statement.address || '-'],
        ['Email', statement.email || '-'],
        ['Mobile', statement.maskedMobile]
    ];
    const right = [
        ['Account', statement.accountName],
        ['Type', statement.accountType || '-'],
        ['Account number', statement.maskedAccountNumber],
        ['Period', formatDate(statement.fromDate) + ' to ' + formatDate(statement.toDate)]
    ];
    const valueX = 82;                       // where the values start inside a box
    const valueWidth = boxWidth - valueX - 8;
    const height = 96;                       // room for 4 rows with one 2-line address
    [[left, MARGIN], [right, MARGIN + boxWidth + 12]].forEach(([rows, x]) => {
        doc.setDrawColor(...BORDER);
        doc.setFillColor(...MIST);
        doc.roundedRect(x, top, boxWidth, height, 6, 6, 'FD');
        let rowY = top + 18;
        rows.forEach(([label, value]) => {
            doc.setFont('helvetica', 'normal');
            doc.setFontSize(8);
            doc.setTextColor(...SLATE);
            doc.text(label, x + 10, rowY);
            doc.setFont('helvetica', 'bold');
            doc.setTextColor(...INK);
            // Long values: the address may wrap to 2 lines; anything else shrinks a little to stay on 1 line
            doc.setFontSize(9);
            let lines = doc.splitTextToSize(pdfText(value), valueWidth);
            if (lines.length > 1 && label !== 'Address') {
                doc.setFontSize(7.5);
                lines = doc.splitTextToSize(pdfText(value), valueWidth);
            }
            lines = lines.slice(0, label === 'Address' ? 2 : 1);
            doc.text(lines, x + valueX, rowY);
            rowY += 17 + (lines.length - 1) * 10;
        });
    });
    return top + height + 16;
}

/** Opening balance, money in, money out, closing balance. */
function drawSummary(doc, statement, top) {
    const items = [
        ['Opening balance', statement.openingBalance],
        ['Total credits', statement.totalCredits],
        ['Total debits', statement.totalDebits],
        ['Closing balance', statement.closingBalance]
    ];
    const width = (PAGE_WIDTH - MARGIN * 2) / items.length;
    items.forEach(([label, value], index) => {
        const x = MARGIN + index * width;
        doc.setFont('helvetica', 'normal');
        doc.setFontSize(8);
        doc.setTextColor(...SLATE);
        doc.text(label, x, top + 10);
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(11);
        doc.setTextColor(...NAVY);
        doc.text('Rs. ' + formatAmount(value), x, top + 26);
    });
    doc.setDrawColor(...BORDER);
    doc.line(MARGIN, top + 38, PAGE_WIDTH - MARGIN, top + 38);
    return top + 52;
}

/** The table header row (teal band). */
function drawTableHeader(doc, top) {
    doc.setFillColor(...TEAL_DARK);
    doc.rect(MARGIN, top, PAGE_WIDTH - MARGIN * 2, 20, 'F');
    doc.setFont('helvetica', 'bold');
    doc.setFontSize(8);
    doc.setTextColor(255, 255, 255);
    COLUMNS.forEach((column) => {
        const x = column.right ? column.x + column.width - 4 : column.x + 4;
        doc.text(column.label, x, top + 13, { align: column.right ? 'right' : 'left' });
    });
    return top + 20;
}

/** All transaction lines; starts a new page (with the table header again) when the page is full. */
function drawTransactions(doc, statement, top) {
    let y = drawTableHeader(doc, top);
    const lines = statement.lines || [];
    if (lines.length === 0) {
        doc.setFont('helvetica', 'normal');
        doc.setFontSize(9);
        doc.setTextColor(...SLATE);
        doc.text('No transactions in this period.', MARGIN + 4, y + 18);
        return;
    }
    lines.forEach((line, index) => {
        doc.setFont('helvetica', 'normal');
        doc.setFontSize(8);
        const descriptionLines = doc.splitTextToSize(pdfText(line.description), COLUMNS[1].width - 8).slice(0, 3);
        const rowHeight = Math.max(18, descriptionLines.length * 10 + 8);
        if (y + rowHeight > FOOTER_TOP) {
            doc.addPage();
            y = drawTableHeader(doc, MARGIN);
        }
        if (index % 2 === 1) {
            doc.setFillColor(...MIST);
            doc.rect(MARGIN, y, PAGE_WIDTH - MARGIN * 2, rowHeight, 'F');
        }
        const values = {
            date: formatDate(line.valueDate),
            reference: pdfText(line.reference),
            debit: formatAmount(line.debit),
            credit: formatAmount(line.credit),
            balance: formatAmount(line.balance)
        };
        doc.setTextColor(...INK);
        COLUMNS.forEach((column) => {
            if (column.key === 'description') {
                doc.text(descriptionLines, column.x + 4, y + 12);
            } else if (column.right) {
                doc.text(values[column.key], column.x + column.width - 4, y + 12, { align: 'right' });
            } else {
                doc.text(values[column.key], column.x + 4, y + 12);
            }
        });
        y += rowHeight;
    });
    if (statement.isTruncated) {
        doc.setFontSize(8);
        doc.setTextColor(...SLATE);
        doc.text('Only the first ' + lines.length + ' transactions are shown. Choose a shorter period to see the rest.', MARGIN + 4, Math.min(y + 14, FOOTER_TOP - 4));
    }
}

/** Bank footer and "Page x of y" on every page (drawn last, when the page count is known). */
function drawFooters(doc, statement) {
    const pages = doc.getNumberOfPages();
    for (let page = 1; page <= pages; page++) {
        doc.setPage(page);
        doc.setDrawColor(...TEAL);
        doc.line(MARGIN, PAGE_HEIGHT - 58, PAGE_WIDTH - MARGIN, PAGE_HEIGHT - 58);
        doc.setFont('helvetica', 'bold');
        doc.setFontSize(8);
        doc.setTextColor(...NAVY);
        doc.text(pdfText(statement.bankName + ' - ' + statement.branch), MARGIN, PAGE_HEIGHT - 45);
        doc.setFont('helvetica', 'normal');
        doc.setTextColor(...SLATE);
        doc.text(pdfText('Helpline ' + statement.helpline + '  |  ' + statement.supportEmail + '  |  Nexora Bank never asks for your password or OTP.'), MARGIN, PAGE_HEIGHT - 34);
        doc.text('Computer-generated statement, no signature needed. Fictional demo bank with synthetic data.', MARGIN, PAGE_HEIGHT - 23);
        doc.text('Page ' + page + ' of ' + pages, PAGE_WIDTH - MARGIN, PAGE_HEIGHT - 45, { align: 'right' });
    }
}

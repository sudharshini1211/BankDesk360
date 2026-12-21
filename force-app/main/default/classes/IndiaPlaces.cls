/**
 * IndiaPlaces (GENERATED - do not edit by hand)
 * Source: scripts/data/india-states-cities.json -> python3 scripts/data/generate-places.py
 * Indian states / union territories and their cities, the same lists as the LWC module nxIndiaPlaces.
 * The State / City fields stay Text (Salesforce refused the Text -> Picklist change, issue #82), so the forms
 * show dependent dropdowns and Apex checks the pair with isValid() before saving.
 */
public with sharing class IndiaPlaces {

    /** State -> its cities. */
    public static final Map<String, List<String>> CITIES_BY_STATE = new Map<String, List<String>>{
        'Andaman and Nicobar Islands' => new List<String>{ 'Port Blair', 'Car Nicobar', 'Diglipur', 'Mayabunder', 'Rangat' },
        'Andhra Pradesh' => new List<String>{ 'Visakhapatnam', 'Vijayawada', 'Guntur', 'Nellore', 'Tirupati', 'Kurnool', 'Kakinada', 'Rajahmundry' },
        'Arunachal Pradesh' => new List<String>{ 'Itanagar', 'Naharlagun', 'Pasighat', 'Tawang', 'Ziro', 'Bomdila' },
        'Assam' => new List<String>{ 'Guwahati', 'Dibrugarh', 'Silchar', 'Jorhat', 'Tezpur', 'Nagaon', 'Tinsukia' },
        'Bihar' => new List<String>{ 'Patna', 'Gaya', 'Bhagalpur', 'Muzaffarpur', 'Darbhanga', 'Purnia', 'Arrah' },
        'Chandigarh' => new List<String>{ 'Chandigarh', 'Manimajra' },
        'Chhattisgarh' => new List<String>{ 'Raipur', 'Bhilai', 'Bilaspur', 'Korba', 'Durg', 'Rajnandgaon' },
        'Dadra and Nagar Haveli and Daman and Diu' => new List<String>{ 'Daman', 'Diu', 'Silvassa' },
        'Delhi' => new List<String>{ 'New Delhi', 'Delhi', 'Dwarka', 'Rohini', 'Saket' },
        'Goa' => new List<String>{ 'Panaji', 'Margao', 'Vasco da Gama', 'Mapusa', 'Ponda' },
        'Gujarat' => new List<String>{ 'Ahmedabad', 'Surat', 'Vadodara', 'Rajkot', 'Bhavnagar', 'Jamnagar', 'Gandhinagar', 'Anand' },
        'Haryana' => new List<String>{ 'Gurugram', 'Faridabad', 'Panipat', 'Ambala', 'Karnal', 'Hisar', 'Rohtak', 'Sonipat' },
        'Himachal Pradesh' => new List<String>{ 'Shimla', 'Dharamshala', 'Mandi', 'Solan', 'Kullu', 'Manali' },
        'Jammu and Kashmir' => new List<String>{ 'Srinagar', 'Jammu', 'Anantnag', 'Baramulla', 'Udhampur', 'Kathua' },
        'Jharkhand' => new List<String>{ 'Ranchi', 'Jamshedpur', 'Dhanbad', 'Bokaro Steel City', 'Hazaribagh', 'Deoghar' },
        'Karnataka' => new List<String>{ 'Bengaluru', 'Mysuru', 'Mangaluru', 'Hubballi', 'Belagavi', 'Kalaburagi', 'Davanagere', 'Shivamogga', 'Udupi', 'Tumakuru' },
        'Kerala' => new List<String>{ 'Kochi', 'Thiruvananthapuram', 'Kozhikode', 'Thrissur', 'Kollam', 'Kannur', 'Alappuzha', 'Kottayam' },
        'Ladakh' => new List<String>{ 'Leh', 'Kargil' },
        'Lakshadweep' => new List<String>{ 'Kavaratti', 'Agatti', 'Minicoy', 'Amini' },
        'Madhya Pradesh' => new List<String>{ 'Bhopal', 'Indore', 'Jabalpur', 'Gwalior', 'Ujjain', 'Sagar', 'Rewa' },
        'Maharashtra' => new List<String>{ 'Mumbai', 'Pune', 'Nagpur', 'Nashik', 'Thane', 'Aurangabad', 'Navi Mumbai', 'Kolhapur', 'Solapur', 'Amravati' },
        'Manipur' => new List<String>{ 'Imphal', 'Thoubal', 'Churachandpur', 'Bishnupur', 'Ukhrul' },
        'Meghalaya' => new List<String>{ 'Shillong', 'Tura', 'Jowai', 'Nongstoin', 'Williamnagar' },
        'Mizoram' => new List<String>{ 'Aizawl', 'Lunglei', 'Champhai', 'Serchhip', 'Kolasib' },
        'Nagaland' => new List<String>{ 'Kohima', 'Dimapur', 'Mokokchung', 'Tuensang', 'Wokha' },
        'Odisha' => new List<String>{ 'Bhubaneswar', 'Cuttack', 'Rourkela', 'Berhampur', 'Sambalpur', 'Puri', 'Balasore' },
        'Puducherry' => new List<String>{ 'Puducherry', 'Karaikal', 'Mahe', 'Yanam' },
        'Punjab' => new List<String>{ 'Ludhiana', 'Amritsar', 'Jalandhar', 'Patiala', 'Bathinda', 'Mohali', 'Pathankot' },
        'Rajasthan' => new List<String>{ 'Jaipur', 'Jodhpur', 'Udaipur', 'Kota', 'Ajmer', 'Bikaner', 'Alwar', 'Bhilwara' },
        'Sikkim' => new List<String>{ 'Gangtok', 'Namchi', 'Gyalshing', 'Mangan', 'Rangpo' },
        'Tamil Nadu' => new List<String>{ 'Chennai', 'Coimbatore', 'Madurai', 'Tiruchirappalli', 'Salem', 'Tirunelveli', 'Vellore', 'Erode', 'Thoothukudi', 'Thanjavur' },
        'Telangana' => new List<String>{ 'Hyderabad', 'Secunderabad', 'Warangal', 'Nizamabad', 'Karimnagar', 'Khammam', 'Mahbubnagar' },
        'Tripura' => new List<String>{ 'Agartala', 'Dharmanagar', 'Kailashahar', 'Belonia', 'Ambassa' },
        'Uttar Pradesh' => new List<String>{ 'Lucknow', 'Kanpur', 'Noida', 'Ghaziabad', 'Agra', 'Varanasi', 'Prayagraj', 'Meerut' },
        'Uttarakhand' => new List<String>{ 'Dehradun', 'Haridwar', 'Rishikesh', 'Haldwani', 'Roorkee', 'Nainital' },
        'West Bengal' => new List<String>{ 'Kolkata', 'Howrah', 'Durgapur', 'Asansol', 'Siliguri', 'Kharagpur', 'Bardhaman' }
    };

    /** True when the city is one of the listed cities of that state. */
    public static Boolean isValid(String state, String city) {
        return state != null && city != null && CITIES_BY_STATE.containsKey(state)
            && CITIES_BY_STATE.get(state).contains(city);
    }
}

proc build_obtpcc {} {
    global configoceanbase maxvuser suppo ntimes _ED
    setlocaltpccvars $configoceanbase
    set ob_ssl_options [check_ob_ssl $configoceanbase]
    set ob_user [ob_username $ob_user $ob_tenant $ob_cluster]
    set ob_pass [ob_password $ob_pass]
    if {$ob_dbase eq "" || [regexp {[`\x00]} $ob_dbase]} {error "Invalid OceanBase database name"}
    if {$ob_distributed_schema && (![string is integer -strict $ob_partition_count] || $ob_partition_count < 1 || $ob_partition_count > 8192)} {
        error "The OceanBase partition count must be between 1 and 8192"
    }
    set message "Create a $ob_count_ware warehouse OceanBase TPROC-C schema in database $ob_dbase\non $ob_host:$ob_port as $ob_user?"
    if {[tk_messageBox -title "Create Schema" -icon question -type yesno -message $message] ne "yes"} {return}
    set maxvuser [expr {$ob_num_vu == 1 || $ob_count_ware == 1 ? 1 : min($ob_num_vu, $ob_count_ware) + 1}]
    set suppo 1
    set ntimes 1
    ed_edit_clear
    set _ED(packagekeyname) "TPROC-C creation"
    if {[catch {load_virtual} message]} {
        puts "Failed to create threads for schema creation: $message"
        return
    }
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end "#!/usr/local/bin/tclsh9.0\n"
    ob_connection_script
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {
if [catch {package require tpcccommon} ] { error "Failed to load tpcc common functions" } else { namespace import tpcccommon::* }

proc NewOrderSQL {bulk} {
    set sql {CREATE PROCEDURE `NEWORD` (
        no_w_id		INTEGER,
        no_max_w_id		INTEGER,
        no_d_id		INTEGER,
        no_c_id		INTEGER,
        no_o_ol_cnt		INTEGER,
        OUT no_c_discount 	DECIMAL(4,4),
        OUT no_c_last 		VARCHAR(16),
        OUT no_c_credit 		VARCHAR(2),
        OUT no_d_tax 		DECIMAL(4,4),
        OUT no_w_tax 		DECIMAL(4,4),
        INOUT no_d_next_o_id 	INTEGER,
        IN timestamp 		DATETIME
        )
    new_order_txn: BEGIN
        DECLARE no_ol_supply_w_id INTEGER;
        DECLARE no_ol_i_id INTEGER;
        DECLARE no_ol_quantity INTEGER;
        DECLARE no_o_all_local INTEGER;
        DECLARE o_id INTEGER;
        DECLARE x INTEGER;
        DECLARE rbk INTEGER;
        DECLARE loop_counter INT;}
    if {$bulk} {
        append sql {
        DECLARE lines_json JSON DEFAULT JSON_ARRAY();
        DECLARE duplicate_stock INT DEFAULT 0;}
    } else {
        append sql {
        DECLARE no_i_price DECIMAL(5,2);
        DECLARE no_ol_amount DECIMAL(6,2);
        DECLARE no_ol_dist_info CHAR(24);}
    }
    append sql {
        DECLARE `Constraint Violation` CONDITION FOR SQLSTATE '23000';
        DECLARE EXIT HANDLER FOR `Constraint Violation` ROLLBACK;
        DECLARE EXIT HANDLER FOR NOT FOUND ROLLBACK;
        SET no_o_all_local = 1;
        SELECT c_discount, c_last, c_credit, w_tax
        INTO no_c_discount, no_c_last, no_c_credit, no_w_tax
        FROM customer, warehouse
        WHERE warehouse.w_id = no_w_id AND customer.c_w_id = no_w_id AND
        customer.c_d_id = no_d_id AND customer.c_id = no_c_id;
        START TRANSACTION;
        SELECT d_next_o_id, d_tax INTO no_d_next_o_id, no_d_tax
        FROM district
        WHERE d_id = no_d_id AND d_w_id = no_w_id FOR UPDATE;
        UPDATE district SET d_next_o_id = d_next_o_id + 1 WHERE d_id = no_d_id AND d_w_id = no_w_id;
        SET o_id = no_d_next_o_id;
        SET rbk = FLOOR(1 + (RAND() * 99));
        SET loop_counter = 1;
        WHILE loop_counter <= no_o_ol_cnt DO
            IF loop_counter = no_o_ol_cnt AND rbk = 1 THEN
                SET no_ol_i_id = 100001;
            ELSE
                SET no_ol_i_id = FLOOR(1 + (RAND() * 100000));
            END IF;
            SET x = FLOOR(1 + (RAND() * 100));
            SET no_ol_supply_w_id = no_w_id;
            IF x = 1 AND no_max_w_id > 1 THEN
                SET no_o_all_local = 0;
                WHILE no_ol_supply_w_id = no_w_id DO
                    SET no_ol_supply_w_id = FLOOR(1 + (RAND() * no_max_w_id));
                END WHILE;
            END IF;
            SET no_ol_quantity = FLOOR(1 + (RAND() * 10));}

    # The fallback and orders with repeated stock keys use the same atomic update.
    set update_stock {UPDATE stock
            SET s_quantity = CASE WHEN s_quantity >= no_ol_quantity + 10
                                  THEN s_quantity - no_ol_quantity
                                  ELSE s_quantity - no_ol_quantity + 91 END
            WHERE s_i_id = no_ol_i_id AND s_w_id = no_ol_supply_w_id;}
    set dist_info {CASE no_d_id
                WHEN 1 THEN s_dist_01 WHEN 2 THEN s_dist_02
                WHEN 3 THEN s_dist_03 WHEN 4 THEN s_dist_04
                WHEN 5 THEN s_dist_05 WHEN 6 THEN s_dist_06
                WHEN 7 THEN s_dist_07 WHEN 8 THEN s_dist_08
                WHEN 9 THEN s_dist_09 WHEN 10 THEN s_dist_10
            END}
    if {$bulk} {
        set order_lines {JSON_TABLE(lines_json, '$[*]' COLUMNS (
                n FOR ORDINALITY, i INT PATH '$.i', w INT PATH '$.w', q INT PATH '$.q'
            )) AS ol}
        append sql {
            IF JSON_CONTAINS(lines_json, JSON_OBJECT('i', no_ol_i_id, 'w', no_ol_supply_w_id)) THEN
                SET duplicate_stock = 1;
            END IF;
            SET lines_json = JSON_ARRAY_APPEND(lines_json, '$',
                JSON_OBJECT('i', no_ol_i_id, 'w', no_ol_supply_w_id, 'q', no_ol_quantity));
            SET loop_counter = loop_counter + 1;
        END WHILE;

        -- An UPDATE join changes a matching stock row only once.
        IF duplicate_stock = 0 THEN
            UPDATE stock s JOIN } $order_lines {
            ON s.s_i_id = ol.i AND s.s_w_id = ol.w
            SET s.s_quantity = CASE WHEN s.s_quantity >= ol.q + 10
                                    THEN s.s_quantity - ol.q
                                    ELSE s.s_quantity - ol.q + 91 END;
        ELSE
            -- Read each original line by ordinal. A variable JSON path can reuse the first line on OceanBase.
            SET loop_counter = 1;
            WHILE loop_counter <= no_o_ol_cnt DO
                SELECT ol.i, ol.w, ol.q INTO no_ol_i_id, no_ol_supply_w_id, no_ol_quantity
                FROM } $order_lines { WHERE ol.n = loop_counter;
                } $update_stock {
                SET loop_counter = loop_counter + 1;
            END WHILE;
        END IF;

        INSERT INTO order_line (ol_o_id, ol_d_id, ol_w_id, ol_number, ol_i_id, ol_supply_w_id, ol_quantity, ol_amount, ol_dist_info)
        SELECT o_id, no_d_id, no_w_id, ol.n, ol.i, ol.w, ol.q,
            CAST(ol.q * i.i_price * (1 + no_w_tax + no_d_tax) * (1 - no_c_discount) AS DECIMAL(6,2)),
            } $dist_info {
        FROM } $order_lines {
        JOIN item i ON i.i_id = ol.i
        JOIN stock s ON s.s_i_id = ol.i AND s.s_w_id = ol.w;
        -- A missing item (including the forced invalid last item) or stock row must abort the whole order.
        IF ROW_COUNT() <> no_o_ol_cnt THEN
            ROLLBACK;
            LEAVE new_order_txn;
        END IF;}
    } else {
        append sql {
            SELECT i_price INTO no_i_price FROM item WHERE i_id = no_ol_i_id;
            } $update_stock {
            SELECT } $dist_info { INTO no_ol_dist_info
            FROM stock WHERE s_i_id = no_ol_i_id AND s_w_id = no_ol_supply_w_id;
            SET no_ol_amount = no_ol_quantity * no_i_price * (1 + no_w_tax + no_d_tax) * (1 - no_c_discount);
            INSERT INTO order_line (ol_o_id, ol_d_id, ol_w_id, ol_number, ol_i_id, ol_supply_w_id, ol_quantity, ol_amount, ol_dist_info)
            VALUES (o_id, no_d_id, no_w_id, loop_counter, no_ol_i_id, no_ol_supply_w_id, no_ol_quantity, no_ol_amount, no_ol_dist_info);
            SET loop_counter = loop_counter + 1;
        END WHILE;}
    }
    append sql {
        INSERT INTO orders (o_id, o_d_id, o_w_id, o_c_id, o_entry_d, o_ol_cnt, o_all_local) VALUES (o_id, no_d_id, no_w_id, no_c_id, timestamp, no_o_ol_cnt, no_o_all_local);
        INSERT INTO new_order (no_o_id, no_d_id, no_w_id) VALUES (o_id, no_d_id, no_w_id);
        COMMIT;
    END }
    return $sql
}

proc CreateNewOrder {ob_handler} {
    # Check the tenant's JSON functions and line numbering without creating a probe procedure.
    set probe {
        SELECT jt.n FROM JSON_TABLE(
            JSON_ARRAY_APPEND(JSON_ARRAY(JSON_OBJECT('i', 1, 'w', 2)), '$', JSON_OBJECT('i', 2, 'w', 1)),
            '$[*]' COLUMNS (n FOR ORDINALITY, i INT PATH '$.i', w INT PATH '$.w')
        ) AS jt
        WHERE JSON_CONTAINS(JSON_ARRAY(JSON_OBJECT('i', 2, 'w', 1, 'q', 3)), JSON_OBJECT('i', jt.i, 'w', jt.w))
    }
    if {[catch {obmysql::sel $ob_handler $probe -flatlist} result] || $result ne "2"} {
        puts "New Order JSON capability check failed ($result)"
    } else {
        # Also check that the tenant accepts the bulk SQL inside a stored procedure.
        set sql [NewOrderSQL true]
        if {![catch {obmysqlexec $ob_handler $sql} message]} {
            puts "Using bulk New Order with JSON_TABLE"
            return
        }
        puts "Cannot create bulk New Order ($message)"
    }
    obmysqlexec $ob_handler [NewOrderSQL false]
    puts "Using row-by-row New Order"
}

proc CreateStoredProcs { ob_handler } {
    puts "CREATING TPCC STORED PROCEDURES"
    # Stored procedure parameters must use the collation of the customer name index.
    set name_columns [obmysql::sel $ob_handler {SELECT COLUMN_NAME, CHARACTER_SET_NAME, COLLATION_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'customer' AND COLUMN_NAME IN ('c_first', 'c_last') ORDER BY COLUMN_NAME} -list]
    if {[llength $name_columns] != 2 || [lindex $name_columns 0 0] ne "c_first" || [lindex $name_columns 1 0] ne "c_last"} {
        error "Cannot determine the OceanBase customer name character set"
    }
    lassign [lindex $name_columns 0] column_name name_charset name_collation
    if {[lrange [lindex $name_columns 1] 1 end] ne [list $name_charset $name_collation] || ![regexp {^[a-zA-Z0-9_]+$} $name_charset] || ![regexp {^[a-zA-Z0-9_]+$} $name_collation]} {
        error "OceanBase customer name columns must have matching character sets and collations"
    }
    obmysql::exec $ob_handler "SET NAMES $name_charset COLLATE $name_collation"
    CreateNewOrder $ob_handler
    set sql(2) { CREATE PROCEDURE `DELIVERY`(
        d_w_id			INTEGER,
        d_o_carrier_id  	INTEGER,
        IN timestamp 		DATETIME
        )
        BEGIN
        DECLARE d_no_o_id	INTEGER;
        DECLARE current_rowid 	INTEGER;
        DECLARE d_d_id	    	INTEGER;
        DECLARE d_c_id        	INTEGER;
        DECLARE d_ol_total	INTEGER;
        DECLARE deliv_data	VARCHAR(100);
        DECLARE loop_counter  	INT;
        DECLARE `Constraint Violation` CONDITION FOR SQLSTATE '23000';
        DECLARE EXIT HANDLER FOR `Constraint Violation` ROLLBACK;
        SET loop_counter = 1;
        START TRANSACTION;
        WHILE loop_counter <= 10 DO
        SET d_d_id = loop_counter;
        SELECT no_o_id INTO d_no_o_id FROM new_order WHERE no_w_id = d_w_id AND no_d_id = d_d_id LIMIT 1;
        DELETE FROM new_order WHERE no_w_id = d_w_id AND no_d_id = d_d_id AND no_o_id = d_no_o_id;
        SELECT o_c_id INTO d_c_id FROM orders
        WHERE o_id = d_no_o_id AND o_d_id = d_d_id AND
        o_w_id = d_w_id;
        UPDATE orders SET o_carrier_id = d_o_carrier_id
        WHERE o_id = d_no_o_id AND o_d_id = d_d_id AND
        o_w_id = d_w_id;
        UPDATE order_line SET ol_delivery_d = timestamp
        WHERE ol_o_id = d_no_o_id AND ol_d_id = d_d_id AND
        ol_w_id = d_w_id;
        SELECT SUM(ol_amount) INTO d_ol_total
        FROM order_line
        WHERE ol_o_id = d_no_o_id AND ol_d_id = d_d_id
        AND ol_w_id = d_w_id;
        UPDATE customer SET c_balance = c_balance + d_ol_total
        WHERE c_id = d_c_id AND c_d_id = d_d_id AND
        c_w_id = d_w_id;
        SET deliv_data = CONCAT(d_d_id,' ',d_no_o_id,' ',timestamp);
        set loop_counter = loop_counter + 1;
        END WHILE;
        COMMIT;
    END }
    set sql(3) { CREATE PROCEDURE `PAYMENT` (
        p_w_id			INTEGER,
        p_d_id			INTEGER,
        p_c_w_id		INTEGER,
        p_c_d_id		INTEGER,
        INOUT p_c_id		INTEGER,
        byname			INTEGER,
        p_h_amount		DECIMAL(6,2),
        INOUT p_c_last	  	VARCHAR(16),
        OUT p_w_street_1  	VARCHAR(20),
        OUT p_w_street_2  	VARCHAR(20),
        OUT p_w_city		VARCHAR(20),
        OUT p_w_state		CHAR(2),
        OUT p_w_zip		CHAR(9),
        OUT p_d_street_1	VARCHAR(20),
        OUT p_d_street_2	VARCHAR(20),
        OUT p_d_city		VARCHAR(20),
        OUT p_d_state		CHAR(2),
        OUT p_d_zip		CHAR(9),
        OUT p_c_first		VARCHAR(16),
        OUT p_c_middle		CHAR(2),
        OUT p_c_street_1	VARCHAR(20),
        OUT p_c_street_2	VARCHAR(20),
        OUT p_c_city		VARCHAR(20),
        OUT p_c_state		CHAR(2),
        OUT p_c_zip		CHAR(9),
        OUT p_c_phone		CHAR(16),
        OUT p_c_since		DATETIME,
        INOUT p_c_credit	CHAR(2),
        OUT p_c_credit_lim 	DECIMAL(12,2),
        OUT p_c_discount	DECIMAL(4,4),
        INOUT p_c_balance 	DECIMAL(12,2),
        OUT p_c_data		VARCHAR(500),
        IN timestamp		DATETIME
        )
        BEGIN
        DECLARE done      	INT DEFAULT 0;
        DECLARE	namecnt		INTEGER;
        DECLARE p_d_name	VARCHAR(11);
        DECLARE p_w_name	VARCHAR(11);
        DECLARE p_c_new_data	VARCHAR(500);
        DECLARE h_data		VARCHAR(30);
        DECLARE loop_counter  	INT;
        DECLARE `Constraint Violation` CONDITION FOR SQLSTATE '23000';
        DECLARE c_byname CURSOR FOR
        SELECT c_first, c_middle, c_id, c_street_1, c_street_2, c_city, c_state, c_zip, c_phone, c_credit, c_credit_lim, c_discount, c_balance, c_since
        FROM customer
        WHERE c_w_id = p_c_w_id AND c_d_id = p_c_d_id AND c_last = p_c_last
        ORDER BY c_first;
        DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = 1;
        DECLARE EXIT HANDLER FOR `Constraint Violation` ROLLBACK;
        START TRANSACTION;
        UPDATE warehouse SET w_ytd = w_ytd + p_h_amount
        WHERE w_id = p_w_id;
        SELECT w_street_1, w_street_2, w_city, w_state, w_zip, w_name
        INTO p_w_street_1, p_w_street_2, p_w_city, p_w_state, p_w_zip, p_w_name
        FROM warehouse
        WHERE w_id = p_w_id;
        UPDATE district SET d_ytd = d_ytd + p_h_amount
        WHERE d_w_id = p_w_id AND d_id = p_d_id;
        SELECT d_street_1, d_street_2, d_city, d_state, d_zip, d_name
        INTO p_d_street_1, p_d_street_2, p_d_city, p_d_state, p_d_zip, p_d_name
        FROM district
        WHERE d_w_id = p_w_id AND d_id = p_d_id;
        IF (byname = 1)
        THEN
        SELECT count(c_id) INTO namecnt
        FROM customer
        WHERE c_last = p_c_last AND c_d_id = p_c_d_id AND c_w_id = p_c_w_id;
        OPEN c_byname;
        IF ( MOD (namecnt, 2) = 1 )
        THEN
        SET namecnt = (namecnt + 1);
        END IF;
        SET loop_counter = 0;
        WHILE loop_counter <= (namecnt/2) DO
        FETCH c_byname
        INTO p_c_first, p_c_middle, p_c_id, p_c_street_1, p_c_street_2, p_c_city,
        p_c_state, p_c_zip, p_c_phone, p_c_credit, p_c_credit_lim, p_c_discount, p_c_balance, p_c_since;
        set loop_counter = loop_counter + 1;
        END WHILE;
        CLOSE c_byname;
        ELSE
        SELECT c_first, c_middle, c_last,
        c_street_1, c_street_2, c_city, c_state, c_zip,
        c_phone, c_credit, c_credit_lim,
        c_discount, c_balance, c_since
        INTO p_c_first, p_c_middle, p_c_last,
        p_c_street_1, p_c_street_2, p_c_city, p_c_state, p_c_zip,
        p_c_phone, p_c_credit, p_c_credit_lim,
        p_c_discount, p_c_balance, p_c_since
        FROM customer
        WHERE c_w_id = p_c_w_id AND c_d_id = p_c_d_id AND c_id = p_c_id;
        END IF;
        SET p_c_balance = ( p_c_balance + p_h_amount );
        IF p_c_credit = 'BC'
        THEN
        SELECT c_data INTO p_c_data
        FROM customer
        WHERE c_w_id = p_c_w_id AND c_d_id = p_c_d_id AND c_id = p_c_id;
        SET h_data = CONCAT(p_w_name,' ',p_d_name);
        SET p_c_new_data = CONCAT(CAST(p_c_id AS CHAR),' ',CAST(p_c_d_id AS CHAR),' ',CAST(p_c_w_id AS CHAR),' ',CAST(p_d_id AS CHAR),' ',CAST(p_w_id AS CHAR),' ',CAST(FORMAT(p_h_amount,2) AS CHAR),CAST(timestamp AS CHAR),h_data);
        SET p_c_new_data = SUBSTR(CONCAT(p_c_new_data,p_c_data),1,500-(LENGTH(p_c_new_data)));
        UPDATE customer
        SET c_balance = p_c_balance, c_data = p_c_new_data
        WHERE c_w_id = p_c_w_id AND c_d_id = p_c_d_id AND
        c_id = p_c_id;
        ELSE
        UPDATE customer SET c_balance = p_c_balance
        WHERE c_w_id = p_c_w_id AND c_d_id = p_c_d_id AND
        c_id = p_c_id;
        END IF;
        SET h_data = CONCAT(p_w_name,' ',p_d_name);
        INSERT INTO history (h_c_d_id, h_c_w_id, h_c_id, h_d_id, h_w_id, h_date, h_amount, h_data)
        VALUES (p_c_d_id, p_c_w_id, p_c_id, p_d_id, p_w_id, timestamp, p_h_amount, h_data);
        COMMIT;
    END }
    set sql(4) { CREATE PROCEDURE `OSTAT` (
        os_w_id                 INTEGER,
        os_d_id                 INTEGER,
        INOUT os_c_id           INTEGER,
        byname                  INTEGER,
        INOUT os_c_last         VARCHAR(16),
        OUT os_c_first          VARCHAR(16),
        OUT os_c_middle         CHAR(2),
        OUT os_c_balance        DECIMAL(12,2),
        OUT os_o_id             INTEGER,
        OUT os_entdate          DATETIME,
        OUT os_o_carrier_id     INTEGER
        )
        BEGIN
        DECLARE  os_ol_i_id 	INTEGER;
        DECLARE  os_ol_supply_w_id INTEGER;
        DECLARE  os_ol_quantity INTEGER;
        DECLARE  os_ol_amount 	INTEGER;
        DECLARE  os_ol_delivery_d 	DATETIME;
        DECLARE done            INT DEFAULT 0;
        DECLARE namecnt         INTEGER;
        DECLARE i               INTEGER;
        DECLARE loop_counter    INT;
        DECLARE no_order_status VARCHAR(100);
        DECLARE os_ol_i_id_array VARCHAR(200);
        DECLARE os_ol_supply_w_id_array VARCHAR(200);
        DECLARE os_ol_quantity_array VARCHAR(200);
        DECLARE os_ol_amount_array VARCHAR(200);
        DECLARE os_ol_delivery_d_array VARCHAR(420);
        DECLARE `Constraint Violation` CONDITION FOR SQLSTATE '23000';
        DECLARE c_name CURSOR FOR
        SELECT c_balance, c_first, c_middle, c_id
        FROM customer
        WHERE c_last = os_c_last AND c_d_id = os_d_id AND c_w_id = os_w_id
        ORDER BY c_first;
        DECLARE c_line CURSOR FOR
        SELECT ol_i_id, ol_supply_w_id, ol_quantity,
        ol_amount, ol_delivery_d
        FROM order_line
        WHERE ol_o_id = os_o_id AND ol_d_id = os_d_id AND ol_w_id = os_w_id;
        DECLARE EXIT HANDLER FOR `Constraint Violation` ROLLBACK;
        DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = 1;
        set no_order_status = '';
        set os_ol_i_id_array = 'CSV,';
        set os_ol_supply_w_id_array = 'CSV,';
        set os_ol_quantity_array = 'CSV,';
        set os_ol_amount_array = 'CSV,';
        set os_ol_delivery_d_array = 'CSV,';
        START TRANSACTION;
        IF ( byname = 1 )
        THEN
        SELECT count(c_id) INTO namecnt
        FROM customer
        WHERE c_last = os_c_last AND c_d_id = os_d_id AND c_w_id = os_w_id;
        IF ( MOD (namecnt, 2) = 1 )
        THEN
        SET namecnt = (namecnt + 1);
        END IF;
        OPEN c_name;
        SET loop_counter = 0;
        WHILE loop_counter <= (namecnt/2) DO
        FETCH c_name
        INTO os_c_balance, os_c_first, os_c_middle, os_c_id;
        set loop_counter = loop_counter + 1;
        END WHILE;
        close c_name;
        ELSE
        SELECT c_balance, c_first, c_middle, c_last
        INTO os_c_balance, os_c_first, os_c_middle, os_c_last
        FROM customer
        WHERE c_id = os_c_id AND c_d_id = os_d_id AND c_w_id = os_w_id;
        END IF;
        set done = 0;
        SELECT o_id, o_carrier_id, o_entry_d
        INTO os_o_id, os_o_carrier_id, os_entdate
        FROM
        (SELECT o_id, o_carrier_id, o_entry_d
        FROM orders where o_d_id = os_d_id AND o_w_id = os_w_id and o_c_id = os_c_id
        ORDER BY o_id DESC) AS sb LIMIT 1;
        IF done THEN
        set no_order_status = 'No orders for customer';
        END IF;
        set done = 0;
        set i = 0;
        OPEN c_line;
        REPEAT
        FETCH c_line INTO os_ol_i_id, os_ol_supply_w_id, os_ol_quantity, os_ol_amount, os_ol_delivery_d;
        IF NOT done THEN
        set os_ol_i_id_array = CONCAT(os_ol_i_id_array,',',CAST(i AS CHAR),',',CAST(os_ol_i_id AS CHAR));
        set os_ol_supply_w_id_array = CONCAT(os_ol_supply_w_id_array,',',CAST(i AS CHAR),',',CAST(os_ol_supply_w_id AS CHAR));
        set os_ol_quantity_array = CONCAT(os_ol_quantity_array,',',CAST(i AS CHAR),',',CAST(os_ol_quantity AS CHAR));
        set os_ol_amount_array = CONCAT(os_ol_amount_array,',',CAST(i AS CHAR),',',CAST(os_ol_amount AS CHAR));
        set os_ol_delivery_d_array = CONCAT(os_ol_delivery_d_array,',',CAST(i AS CHAR),',',CAST(os_ol_delivery_d AS CHAR));
        set i = i+1;
        END IF;
        UNTIL done END REPEAT;
        CLOSE c_line;
        COMMIT;
    END }
    set sql(5) { CREATE PROCEDURE `SLEV` (
        st_w_id                 INTEGER,
        st_d_id                 INTEGER,
        threshold               INTEGER,
        OUT stock_count		INTEGER
        )
        BEGIN
        DECLARE st_o_id         INTEGER;
        DECLARE `Constraint Violation` CONDITION FOR SQLSTATE '23000';
        DECLARE EXIT HANDLER FOR `Constraint Violation` ROLLBACK;
        DECLARE EXIT HANDLER FOR NOT FOUND ROLLBACK;
        START TRANSACTION;
        SELECT d_next_o_id INTO st_o_id
        FROM district
        WHERE d_w_id=st_w_id AND d_id=st_d_id;
        SELECT COUNT(DISTINCT (s_i_id)) INTO stock_count
        FROM order_line, stock
        WHERE ol_w_id = st_w_id AND
        ol_d_id = st_d_id AND (ol_o_id < st_o_id) AND
        ol_o_id >= (st_o_id - 20) AND s_w_id = st_w_id AND
        s_i_id = ol_i_id AND s_quantity < threshold;
        COMMIT;
    END }
    for { set i 2 } { $i <= 5 } { incr i } {
        obmysqlexec $ob_handler $sql($i)
    }
    return
}

proc CreateDatabase {handle db} {
    puts "CHECKING DATABASE $db"
    obmysqlexec $handle "CREATE DATABASE IF NOT EXISTS `$db` CHARACTER SET latin1 COLLATE latin1_swedish_ci"
    obmysqluse $handle $db
    if {[llength [obmysql::sel $handle "SHOW TABLES" -flatlist]]} {
        error "Database $db is not empty. Specify a new or empty database."
    }
    obmysqlexec $handle "SET FOREIGN_KEY_CHECKS = 0"
}

proc GatherStatistics { ob_handler } {
    puts "GATHERING SCHEMA STATISTICS"
    set sql(1) "analyze table customer, district, history, item, new_order, orders, order_line, stock, warehouse"
    obmysqlexec $ob_handler $sql(1)
    return
}

proc CreateTables {ob_handler database distributed partition_count history_pk host port ssl_options user password} {
    puts "CREATING OCEANBASE TPROC-C TABLES"
    set history_null NULL
    set history_key ""
    if {$history_pk} {
        set history_key ",\n  `id` INT NOT NULL AUTO_INCREMENT INVISIBLE,"
        if {$distributed} {
            set history_null "NOT NULL"
            append history_key "\nPRIMARY KEY (`h_w_id`, `id`)"
        } else {
            append history_key "\nPRIMARY KEY (`id`)"
        }
    }
    # Use full customer name columns so OceanBase can use the index for name lookups.
    set sql(customer) "CREATE TABLE `customer` (
  `c_id` INT(5) NOT NULL,
  `c_d_id` INT(2) NOT NULL,
  `c_w_id` INT(6) NOT NULL,
  `c_first` VARCHAR(16) BINARY NULL,
  `c_middle` CHAR(2) BINARY NULL,
  `c_last` VARCHAR(16) BINARY NULL,
  `c_street_1` VARCHAR(20) BINARY NULL,
  `c_street_2` VARCHAR(20) BINARY NULL,
  `c_city` VARCHAR(20) BINARY NULL,
  `c_state` CHAR(2) BINARY NULL,
  `c_zip` CHAR(9) BINARY NULL,
  `c_phone` CHAR(16) BINARY NULL,
  `c_since` DATETIME NULL,
  `c_credit` CHAR(2) BINARY NULL,
  `c_credit_lim` DECIMAL(12, 2) NULL,
  `c_discount` DECIMAL(4, 4) NULL,
  `c_balance` DECIMAL(12, 2) NULL,
  `c_ytd_payment` DECIMAL(12, 2) NULL,
  `c_payment_cnt` INT(8) NULL,
  `c_delivery_cnt` INT(8) NULL,
  `c_data` VARCHAR(500) BINARY NULL,
PRIMARY KEY (`c_w_id`,`c_d_id`,`c_id`),
KEY c_w_id (`c_w_id`,`c_d_id`,`c_last`,`c_first`)
)
ENGINE = InnoDB"
    set sql(district) "CREATE TABLE `district` (
  `d_id` INT(2) NOT NULL,
  `d_w_id` INT(6) NOT NULL,
  `d_ytd` DECIMAL(12, 2) NULL,
  `d_tax` DECIMAL(4, 4) NULL,
  `d_next_o_id` INT NULL,
  `d_name` VARCHAR(10) BINARY NULL,
  `d_street_1` VARCHAR(20) BINARY NULL,
  `d_street_2` VARCHAR(20) BINARY NULL,
  `d_city` VARCHAR(20) BINARY NULL,
  `d_state` CHAR(2) BINARY NULL,
  `d_zip` CHAR(9) BINARY NULL,
PRIMARY KEY (`d_w_id`,`d_id`)
)
ENGINE = InnoDB"
    set sql(history) "CREATE TABLE `history` (
  `h_c_id` INT NULL,
  `h_c_d_id` INT NULL,
  `h_c_w_id` INT NULL,
  `h_d_id` INT NULL,
  `h_w_id` INT $history_null,
  `h_date` DATETIME NULL,
  `h_amount` DECIMAL(6, 2) NULL,
  `h_data` VARCHAR(24) BINARY NULL$history_key
)
ENGINE = InnoDB"
    set sql(item) "CREATE TABLE `item` (
  `i_id` INT(6) NOT NULL,
  `i_im_id` INT NULL,
  `i_name` VARCHAR(24) BINARY NULL,
  `i_price` DECIMAL(5, 2) NULL,
  `i_data` VARCHAR(50) BINARY NULL,
PRIMARY KEY (`i_id`)
)
ENGINE = InnoDB"
    set sql(new_order) "CREATE TABLE `new_order` (
  `no_w_id` INT NOT NULL,
  `no_d_id` INT NOT NULL,
  `no_o_id` INT NOT NULL,
PRIMARY KEY (`no_w_id`, `no_d_id`, `no_o_id`)
)
ENGINE = InnoDB"
    set sql(orders) "CREATE TABLE `orders` (
  `o_id` INT NOT NULL,
  `o_w_id` INT NOT NULL,
  `o_d_id` INT NOT NULL,
  `o_c_id` INT NULL,
  `o_carrier_id` INT NULL,
  `o_ol_cnt` INT NULL,
  `o_all_local` INT NULL,
  `o_entry_d` DATETIME NULL,
PRIMARY KEY (`o_w_id`,`o_d_id`,`o_id`),
KEY o_w_id (`o_w_id`,`o_d_id`,`o_c_id`,`o_id`)
)
ENGINE = InnoDB"
    set sql(order_line) "CREATE TABLE `order_line` (
  `ol_w_id` INT NOT NULL,
  `ol_d_id` INT NOT NULL,
  `ol_o_id` INT NOT NULL,
  `ol_number` INT NOT NULL,
  `ol_i_id` INT NULL,
  `ol_delivery_d` DATETIME NULL,
  `ol_amount` INT NULL,
  `ol_supply_w_id` INT NULL,
  `ol_quantity` INT NULL,
  `ol_dist_info` CHAR(24) BINARY NULL,
PRIMARY KEY (`ol_w_id`,`ol_d_id`,`ol_o_id`,`ol_number`)
)
ENGINE = InnoDB"
    set sql(stock) "CREATE TABLE `stock` (
  `s_i_id` INT(6) NOT NULL,
  `s_w_id` INT(6) NOT NULL,
  `s_quantity` INT(6) NULL,
  `s_dist_01` CHAR(24) BINARY NULL,
  `s_dist_02` CHAR(24) BINARY NULL,
  `s_dist_03` CHAR(24) BINARY NULL,
  `s_dist_04` CHAR(24) BINARY NULL,
  `s_dist_05` CHAR(24) BINARY NULL,
  `s_dist_06` CHAR(24) BINARY NULL,
  `s_dist_07` CHAR(24) BINARY NULL,
  `s_dist_08` CHAR(24) BINARY NULL,
  `s_dist_09` CHAR(24) BINARY NULL,
  `s_dist_10` CHAR(24) BINARY NULL,
  `s_ytd` BIGINT(10) NULL,
  `s_order_cnt` INT(6) NULL,
  `s_remote_cnt` INT(6) NULL,
  `s_data` VARCHAR(50) BINARY NULL,
PRIMARY KEY (`s_w_id`,`s_i_id`)
)
ENGINE = InnoDB"
    set sql(warehouse) "CREATE TABLE `warehouse` (
  `w_id` INT(6) NOT NULL,
  `w_ytd` DECIMAL(12, 2) NULL,
  `w_tax` DECIMAL(4, 4) NULL,
  `w_name` VARCHAR(10) BINARY NULL,
  `w_street_1` VARCHAR(20) BINARY NULL,
  `w_street_2` VARCHAR(20) BINARY NULL,
  `w_city` VARCHAR(20) BINARY NULL,
  `w_state` CHAR(2) BINARY NULL,
  `w_zip` CHAR(9) BINARY NULL,
PRIMARY KEY (`w_id`)
)
ENGINE = InnoDB"
    if {!$distributed} {
        foreach table {customer district history item new_order orders order_line stock warehouse} {
            obmysqlexec $ob_handler $sql($table)
        }
        return
    }

    # Collocate warehouse data and replicate ITEM to each server.
    set database_name [string tolower $database]
    regsub -all {[^a-z0-9_]} $database_name _ database_name
    set tablegroup "hdb_[string range $database_name 0 55]_tg"
    obmysqlexec $ob_handler "CREATE TABLEGROUP IF NOT EXISTS $tablegroup SHARDING = 'PARTITION'"
    obmysqlexec $ob_handler "ALTER TABLEGROUP $tablegroup SHARDING = 'PARTITION'"
    foreach {table key} {
        customer c_w_id district d_w_id history h_w_id new_order no_w_id
        orders o_w_id order_line ol_w_id stock s_w_id warehouse w_id
    } {
        append sql($table) "\nTABLEGROUP = $tablegroup\nPARTITION BY HASH (`$key`) PARTITIONS $partition_count"
        obmysqlexec $ob_handler $sql($table)
    }
    append sql(item) "\nDUPLICATE_SCOPE = 'CLUSTER'"
    # Creating the first duplicate table initializes the broadcast log stream.
    # Some OBProxy versions close that session even though the DDL succeeds, so
    # isolate it from the schema loader connection and verify after reconnecting.
    set item_handler [ConnectToOceanBase $host $port $ssl_options $user $password]
    obmysqluse $item_handler $database
    if {[catch {obmysqlexec $item_handler $sql(item)} item_message item_options]} {
        catch {obmysqlclose $item_handler}
        set item_handler [ConnectToOceanBase $host $port $ssl_options $user $password]
        obmysqluse $item_handler $database
        set item_definition [obmysql::sel $item_handler "SHOW CREATE TABLE `item`" -list]
        if {![string match {*DUPLICATE_SCOPE = 'CLUSTER'*} [lindex $item_definition 0 1]]} {
            catch {obmysqlclose $item_handler}
            return -options $item_options $item_message
        }
    }
    obmysqlclose $item_handler
}

proc gettimestamp { } {
    set tstamp [ clock format [ clock seconds ] -format %Y%m%d%H%M%S ]
    return $tstamp
}

proc Customer { ob_handler d_id w_id CUST_PER_DIST } {
    set globArray [ list 0 1 2 3 4 5 6 7 8 9 A B C D E F G H I J K L M N O P Q R S T U V W X Y Z a b c d e f g h i j k l m n o p q r s t u v w x y z ]
    set namearr [list BAR OUGHT ABLE PRI PRES ESE ANTI CALLY ATION EING]
    set chalen [ llength $globArray ]
    set bld_cnt 1
    set c_d_id $d_id
    set c_w_id $w_id
    set c_middle "OE"
    set c_balance -10.0
    set c_credit_lim 50000
    set h_amount 10.0
    puts "Loading Customer for DID=$d_id WID=$w_id"
    for {set c_id 1} {$c_id <= $CUST_PER_DIST } {incr c_id } {
        set c_first [ MakeAlphaString 8 16 $globArray $chalen ]
        if { $c_id <= 1000 } {
            set c_last [ Lastname [ expr {$c_id - 1} ] $namearr ]
        } else {
            set nrnd [ NURand 255 0 999 123 ]
            set c_last [ Lastname $nrnd $namearr ]
        }
        set c_add [ MakeAddress $globArray $chalen ]
        set c_phone [ MakeNumberString ]
        if { [RandomNumber 0 1] eq 1 } {
            set c_credit "GC"
        } else {
            set c_credit "BC"
        }
        set disc_ran [ RandomNumber 0 50 ]
        set c_discount [ expr {$disc_ran / 100.0} ]
        set c_data [ MakeAlphaString 300 500 $globArray $chalen ]
        append c_val_list ('$c_id', '$c_d_id', '$c_w_id', '$c_first', '$c_middle', '$c_last', '[ lindex $c_add 0 ]', '[ lindex $c_add 1 ]', '[ lindex $c_add 2 ]', '[ lindex $c_add 3 ]', '[ lindex $c_add 4 ]', '$c_phone', str_to_date('[ gettimestamp ]','%Y%m%d%H%i%s'), '$c_credit', '$c_credit_lim', '$c_discount', '$c_balance', '$c_data', '10.0', '1', '0')
        set h_data [ MakeAlphaString 12 24 $globArray $chalen ]
        append h_val_list ('$c_id', '$c_d_id', '$c_w_id', '$c_w_id', '$c_d_id', str_to_date([ gettimestamp ],'%Y%m%d%H%i%s'), '$h_amount', '$h_data')
        if { $bld_cnt<= 999 } {
            append c_val_list ,
            append h_val_list ,
        }
        incr bld_cnt
        if { ![ expr {$c_id % 1000} ] } {
            obmysql::exec $ob_handler "insert into customer (`c_id`, `c_d_id`, `c_w_id`, `c_first`, `c_middle`, `c_last`, `c_street_1`, `c_street_2`, `c_city`, `c_state`, `c_zip`, `c_phone`, `c_since`, `c_credit`, `c_credit_lim`, `c_discount`, `c_balance`, `c_data`, `c_ytd_payment`, `c_payment_cnt`, `c_delivery_cnt`) values $c_val_list"
            obmysql::exec $ob_handler "insert into history (`h_c_id`, `h_c_d_id`, `h_c_w_id`, `h_w_id`, `h_d_id`, `h_date`, `h_amount`, `h_data`) values $h_val_list"
            obmysql::commit $ob_handler
            set bld_cnt 1
            unset c_val_list
            unset h_val_list
        }
    }
    puts "Customer Done"
    return
}

proc Orders { ob_handler d_id w_id MAXITEMS ORD_PER_DIST } {
    set globArray [ list 0 1 2 3 4 5 6 7 8 9 A B C D E F G H I J K L M N O P Q R S T U V W X Y Z a b c d e f g h i j k l m n o p q r s t u v w x y z ]
    set chalen [ llength $globArray ]
    set bld_cnt 1
    puts "Loading Orders for D=$d_id W=$w_id"
    set o_d_id $d_id
    set o_w_id $w_id
    for {set i 1} {$i <= $ORD_PER_DIST } {incr i } {
        set cust($i) $i
    }
    for {set i 1} {$i <= $ORD_PER_DIST } {incr i } {
        set r [ RandomNumber $i $ORD_PER_DIST ]
        set t $cust($i)
        set cust($i) $cust($r)
        set $cust($r) $t
    }
    set e ""
    for {set o_id 1} {$o_id <= $ORD_PER_DIST } {incr o_id } {
        set o_c_id $cust($o_id)
        set o_carrier_id [ RandomNumber 1 10 ]
        set o_ol_cnt [ RandomNumber 5 15 ]
        if { $o_id > 2100 } {
            set e "o1"
            append o_val_list ('$o_id', '$o_c_id', '$o_d_id', '$o_w_id', str_to_date([ gettimestamp ],'%Y%m%d%H%i%s'), null, '$o_ol_cnt', '1')
            set e "no1"
            append no_val_list ('$o_id', '$o_d_id', '$o_w_id')
        } else {
            set e "o3"
            append o_val_list ('$o_id', '$o_c_id', '$o_d_id', '$o_w_id', str_to_date([ gettimestamp ],'%Y%m%d%H%i%s'), '$o_carrier_id', '$o_ol_cnt', '1')
        }
        for {set ol 1} {$ol <= $o_ol_cnt } {incr ol } {
            set ol_i_id [ RandomNumber 1 $MAXITEMS ]
            set ol_supply_w_id $o_w_id
            set ol_quantity 5
            set ol_amount 0.0
            set ol_dist_info [ MakeAlphaString 24 24 $globArray $chalen ]
            if { $o_id > 2100 } {
                set e "ol1"
                append ol_val_list ('$o_id', '$o_d_id', '$o_w_id', '$ol', '$ol_i_id', '$ol_supply_w_id', '$ol_quantity', '$ol_amount', '$ol_dist_info', null)
                if { $bld_cnt<= 99 } { append ol_val_list , } else {
                    if { $ol != $o_ol_cnt } { append ol_val_list , }
                }
            } else {
                set amt_ran [ RandomNumber 10 10000 ]
                set ol_amount [ expr {$amt_ran / 100.0} ]
                set e "ol2"
                append ol_val_list ('$o_id', '$o_d_id', '$o_w_id', '$ol', '$ol_i_id', '$ol_supply_w_id', '$ol_quantity', '$ol_amount', '$ol_dist_info', str_to_date([ gettimestamp ],'%Y%m%d%H%i%s'))
                if { $bld_cnt<= 99 } { append ol_val_list , } else {
                    if { $ol != $o_ol_cnt } { append ol_val_list , }
                }
            }
        }
        if { $bld_cnt<= 99 } {
            append o_val_list ,
            if { $o_id > 2100 } {
                append no_val_list ,
            }
        }
        incr bld_cnt
        if { ![ expr {$o_id % 100} ] } {
            if { ![ expr {$o_id % 1000} ] } {
                puts "...$o_id"
            }
            obmysql::exec $ob_handler "insert into orders (`o_id`, `o_c_id`, `o_d_id`, `o_w_id`, `o_entry_d`, `o_carrier_id`, `o_ol_cnt`, `o_all_local`) values $o_val_list"
            if { $o_id > 2100 } {
                obmysql::exec $ob_handler "insert into new_order (`no_o_id`, `no_d_id`, `no_w_id`) values $no_val_list"
            }
            obmysql::exec $ob_handler "insert into order_line (`ol_o_id`, `ol_d_id`, `ol_w_id`, `ol_number`, `ol_i_id`, `ol_supply_w_id`, `ol_quantity`, `ol_amount`, `ol_dist_info`, `ol_delivery_d`) values $ol_val_list"
            obmysql::commit $ob_handler
            set bld_cnt 1
            unset o_val_list
            unset -nocomplain no_val_list
            unset ol_val_list
        }
    }
    obmysql::commit $ob_handler
    puts "Orders Done"
    return
}

proc LoadItems { ob_handler MAXITEMS } {
    set globArray [ list 0 1 2 3 4 5 6 7 8 9 A B C D E F G H I J K L M N O P Q R S T U V W X Y Z a b c d e f g h i j k l m n o p q r s t u v w x y z ]
    set chalen [ llength $globArray ]
    puts "Loading Item"
    for {set i 0} {$i < [ expr {$MAXITEMS/10} ] } {incr i } {
        set orig($i) 0
    }
    for {set i 0} {$i < [ expr {$MAXITEMS/10} ] } {incr i } {
        set pos [ RandomNumber 0 $MAXITEMS ]
        set orig($pos) 1
    }
    for {set i_id 1} {$i_id <= $MAXITEMS } {incr i_id } {
        set i_im_id [ RandomNumber 1 10000 ]
        set i_name [ MakeAlphaString 14 24 $globArray $chalen ]
        set i_price_ran [ RandomNumber 100 10000 ]
        set i_price [ format "%4.2f" [ expr {$i_price_ran / 100.0} ] ]
        set i_data [ MakeAlphaString 26 50 $globArray $chalen ]
        if { [ info exists orig($i_id) ] } {
            if { $orig($i_id) eq 1 } {
                set first [ RandomNumber 0 [ expr {[ string length $i_data] - 8}] ]
                set last [ expr {$first + 8} ]
                set i_data [ string replace $i_data $first $last "original" ]
            }
        }
        obmysql::exec $ob_handler "insert into item (`i_id`, `i_im_id`, `i_name`, `i_price`, `i_data`) VALUES ('$i_id', '$i_im_id', '$i_name', '$i_price', '$i_data')"
        if { ![ expr {$i_id % 50000} ] } {
            puts "Loading Items - $i_id"
        }
    }
    obmysql::commit $ob_handler
    puts "Item done"
    return
}

proc Stock { ob_handler w_id MAXITEMS } {
    set globArray [ list 0 1 2 3 4 5 6 7 8 9 A B C D E F G H I J K L M N O P Q R S T U V W X Y Z a b c d e f g h i j k l m n o p q r s t u v w x y z ]
    set chalen [ llength $globArray ]
    set bld_cnt 1
    puts "Loading Stock Wid=$w_id"
    set s_w_id $w_id
    for {set i 0} {$i < [ expr {$MAXITEMS/10} ] } {incr i } {
        set orig($i) 0
    }
    for {set i 0} {$i < [ expr {$MAXITEMS/10} ] } {incr i } {
        set pos [ RandomNumber 0 $MAXITEMS ]
        set orig($pos) 1
    }
    for {set s_i_id 1} {$s_i_id <= $MAXITEMS } {incr s_i_id } {
        set s_quantity [ RandomNumber 10 100 ]
        set s_dist_01 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_02 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_03 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_04 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_05 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_06 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_07 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_08 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_09 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_dist_10 [ MakeAlphaString 24 24 $globArray $chalen ]
        set s_data [ MakeAlphaString 26 50 $globArray $chalen ]
        if { [ info exists orig($s_i_id) ] } {
            if { $orig($s_i_id) eq 1 } {
                set first [ RandomNumber 0 [ expr {[ string length $s_data]} - 8 ] ]
                set last [ expr {$first + 8} ]
                set s_data [ string replace $s_data $first $last "original" ]
            }
        }
        append val_list ('$s_i_id', '$s_w_id', '$s_quantity', '$s_dist_01', '$s_dist_02', '$s_dist_03', '$s_dist_04', '$s_dist_05', '$s_dist_06', '$s_dist_07', '$s_dist_08', '$s_dist_09', '$s_dist_10', '$s_data', '0', '0', '0')
        if { $bld_cnt<= 999 } {
            append val_list ,
        }
        incr bld_cnt
        if { ![ expr {$s_i_id % 1000} ] } {
            obmysql::exec $ob_handler "insert into stock (`s_i_id`, `s_w_id`, `s_quantity`, `s_dist_01`, `s_dist_02`, `s_dist_03`, `s_dist_04`, `s_dist_05`, `s_dist_06`, `s_dist_07`, `s_dist_08`, `s_dist_09`, `s_dist_10`, `s_data`, `s_ytd`, `s_order_cnt`, `s_remote_cnt`) values $val_list"
            obmysql::commit $ob_handler
            set bld_cnt 1
            unset val_list
        }
        if { ![ expr {$s_i_id % 20000} ] } {
            puts "Loading Stock - $s_i_id"
        }
    }
    obmysql::commit $ob_handler
    puts "Stock done"
    return
}

proc District { ob_handler w_id DIST_PER_WARE } {
    set globArray [ list 0 1 2 3 4 5 6 7 8 9 A B C D E F G H I J K L M N O P Q R S T U V W X Y Z a b c d e f g h i j k l m n o p q r s t u v w x y z ]
    set chalen [ llength $globArray ]
    puts "Loading District"
    set d_w_id $w_id
    set d_ytd 30000.0
    set d_next_o_id 3001
    for {set d_id 1} {$d_id <= $DIST_PER_WARE } {incr d_id } {
        set d_name [ MakeAlphaString 6 10 $globArray $chalen ]
        set d_add [ MakeAddress $globArray $chalen ]
        set d_tax_ran [ RandomNumber 10 20 ]
        set d_tax [ string replace [ format "%.2f" [ expr {$d_tax_ran / 100.0} ] ] 0 0 "" ]
        obmysql::exec $ob_handler "insert into district (`d_id`, `d_w_id`, `d_name`, `d_street_1`, `d_street_2`, `d_city`, `d_state`, `d_zip`, `d_tax`, `d_ytd`, `d_next_o_id`) values ('$d_id', '$d_w_id', '$d_name', '[ lindex $d_add 0 ]', '[ lindex $d_add 1 ]', '[ lindex $d_add 2 ]', '[ lindex $d_add 3 ]', '[ lindex $d_add 4 ]', '$d_tax', '$d_ytd', '$d_next_o_id')"
    }
    obmysql::commit $ob_handler
    puts "District done"
    return
}

proc LoadWare { ob_handler ware_start count_ware MAXITEMS DIST_PER_WARE } {
    set globArray [ list 0 1 2 3 4 5 6 7 8 9 A B C D E F G H I J K L M N O P Q R S T U V W X Y Z a b c d e f g h i j k l m n o p q r s t u v w x y z ]
    set chalen [ llength $globArray ]
    puts "Loading Warehouse"
    set w_ytd 300000.00
    for {set w_id $ware_start } {$w_id <= $count_ware } {incr w_id } {
        set w_name [ MakeAlphaString 6 10 $globArray $chalen ]
        set add [ MakeAddress $globArray $chalen ]
        set w_tax_ran [ RandomNumber 10 20 ]
        set w_tax [ string replace [ format "%.2f" [ expr {$w_tax_ran / 100.0} ] ] 0 0 "" ]
        obmysql::exec $ob_handler "insert into warehouse (`w_id`, `w_name`, `w_street_1`, `w_street_2`, `w_city`, `w_state`, `w_zip`, `w_tax`, `w_ytd`) values ('$w_id', '$w_name', '[ lindex $add 0 ]', '[ lindex $add 1 ]', '[ lindex $add 2 ]' , '[ lindex $add 3 ]', '[ lindex $add 4 ]', '$w_tax', '$w_ytd')"
        Stock $ob_handler $w_id $MAXITEMS
        District $ob_handler $w_id $DIST_PER_WARE
        obmysql::commit $ob_handler
    }
}

proc LoadCust { ob_handler ware_start count_ware CUST_PER_DIST DIST_PER_WARE } {
    for {set w_id $ware_start} {$w_id <= $count_ware } {incr w_id } {
        for {set d_id 1} {$d_id <= $DIST_PER_WARE } {incr d_id } {
            Customer $ob_handler $d_id $w_id $CUST_PER_DIST
        }
    }
    obmysql::commit $ob_handler
    return
}

proc LoadOrd { ob_handler ware_start count_ware MAXITEMS ORD_PER_DIST DIST_PER_WARE } {
    for {set w_id $ware_start} {$w_id <= $count_ware } {incr w_id } {
        for {set d_id 1} {$d_id <= $DIST_PER_WARE } {incr d_id } {
            Orders $ob_handler $d_id $w_id $MAXITEMS $ORD_PER_DIST
        }
    }
    obmysql::commit $ob_handler
    return
}

proc do_tpcc {host port ssl_options count_ware user password db distributed partition_count history_pk num_vu} {
    set MAXITEMS 100000
    set CUST_PER_DIST 3000
    set DIST_PER_WARE 10
    set ORD_PER_DIST 3000
    if {$num_vu > $count_ware} {set num_vu $count_ware}
    if {$num_vu > 1 && [chk_thread] eq "TRUE"} {
        set threaded "MULTI-THREADED"
        lassign [findvuposition] myposition totalvirtualusers
        switch $myposition {
            1 {
                puts "Monitor Thread"
                tsv::lappend common thrdlst monitor
                for {set th 1} {$th <= $totalvirtualusers} {incr th} {
                    tsv::lappend common thrdlst idle
                }
                tsv::set application load "WAIT"
            }
            default {
                puts "Worker Thread"
                if {$myposition - 1 > $count_ware} {puts "No Warehouses to Create"; return}
            }
        }
    } else {
        set threaded "SINGLE-THREADED"
    }

    if {$threaded eq "SINGLE-THREADED" || $myposition == 1} {
        try {
            puts "CREATING [string toupper $db] SCHEMA"
            set ob_handler [ConnectToOceanBase $host $port $ssl_options $user $password]
            CreateDatabase $ob_handler $db
            CreateTables $ob_handler $db $distributed $partition_count $history_pk $host $port $ssl_options $user $password
            if {$threaded eq "MULTI-THREADED"} {tsv::set application load "READY"}
            LoadItems $ob_handler $MAXITEMS
            if {$threaded eq "MULTI-THREADED" && [loader_monitor $totalvirtualusers] eq "ABORT"} {return}
        } on error {message options} {
            if {$threaded eq "MULTI-THREADED"} {tsv::set application load "ERROR"}
            return -options $options $message
        }
    }

    if {$threaded eq "SINGLE-THREADED" || $myposition != 1} {
        try {
            if {$threaded eq "MULTI-THREADED"} {
                puts "Waiting for Monitor Thread..."
                if {[loader_wait_ready 48 5000] eq "ABORT"} {return}
                set ob_handler [ConnectToOceanBase $host $port $ssl_options $user $password $db]
                lassign [findchunk $num_vu $count_ware $myposition] chunk mystart myend
                puts "Loading $chunk Warehouses start:$mystart end:$myend"
                loader_set_state $myposition active
            } else {
                set mystart 1
                set myend $count_ware
            }
            puts "Start:[clock format [clock seconds]]"
            LoadWare $ob_handler $mystart $myend $MAXITEMS $DIST_PER_WARE
            LoadCust $ob_handler $mystart $myend $CUST_PER_DIST $DIST_PER_WARE
            LoadOrd $ob_handler $mystart $myend $MAXITEMS $ORD_PER_DIST $DIST_PER_WARE
            obmysql::commit $ob_handler
            puts "End:[clock format [clock seconds]]"
            if {$threaded eq "MULTI-THREADED"} {loader_set_state $myposition done}
        } on error {message options} {
            if {$threaded eq "MULTI-THREADED"} {loader_set_state $myposition error}
            return -options $options $message
        }
    }
    if {$threaded eq "SINGLE-THREADED" || $myposition == 1} {
        CreateStoredProcs $ob_handler
        GatherStatistics $ob_handler
        puts "[string toupper $db] SCHEMA COMPLETE"
    }
    obmysqlclose $ob_handler
}
}
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end [list do_tpcc $ob_host $ob_port $ob_ssl_options $ob_count_ware $ob_user $ob_pass $ob_dbase \
        $ob_distributed_schema $ob_partition_count $ob_history_pk $ob_num_vu]
}

proc loadobtpcc {} {
    ob_tpcc_driver false
}

proc loadtimedobtpcc {} {
    ob_tpcc_driver true
}

proc ob_tpcc_driver {timed} {
    global _ED configoceanbase
    setlocaltpccvars $configoceanbase
    set ob_ssl_options [check_ob_ssl $configoceanbase]
    set ob_user [ob_username $ob_user $ob_tenant $ob_cluster]
    set ob_pass [ob_password $ob_pass]
    global opmode
    if {!$timed && $ob_allwarehouse} {error "Use All Warehouses requires the Timed Driver Script"}
    if {!$timed && $ob_async_scale} {error "Asynchronous Scaling requires the Timed Driver Script"}
    if {!$timed && $ob_timeprofile} {error "Time Profile requires the Timed Driver Script"}
    if {$ob_connect_pool && $ob_no_stored_procs} {error "Cluster Connect Pool requires stored procedures"}
    if {$ob_connect_pool} {set ob_prepared true}
    if {$ob_no_stored_procs} {set ob_prepared false}
    if {$ob_async_scale} {set ob_keyandthink true}
    ed_edit_clear
    .ed_mainFrame.notebook select .ed_mainFrame.mainwin
    set _ED(packagekeyname) "OceanBase TPROC-C"
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end "#!/usr/local/bin/tclsh9.0
#OPTIONS
global host port ssl_options user password db total_iterations prepare RAISEERROR KEYANDTHINK
global timed async_scale async_verbose connect_pool myposition totalvirtualusers allwarehouses
[list set host $ob_host]
[list set port $ob_port]
[list set ssl_options $ob_ssl_options]
[list set user $ob_user]
[list set password $ob_pass]
[list set db $ob_dbase]
[list set total_iterations $ob_total_iterations]
[list set RAISEERROR $ob_raiseerror]
[list set KEYANDTHINK $ob_keyandthink]
[list set prepare $ob_prepared]
set timed $timed
[list set rampup $ob_rampup]
[list set duration $ob_duration]
[list set mode $opmode]
[list set connect_pool $ob_connect_pool]
[list set async_scale $ob_async_scale]
[list set async_client $ob_async_client]
[list set async_delay $ob_async_delay]
[list set async_verbose $ob_async_verbose]
#OPTIONS
"
    ob_connection_script
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {
if [catch {package require tpcccommon} ] { error "Failed to load tpcc common functions" } else { namespace import tpcccommon::* }

if {$async_scale} {package require promise}
proc gettimestamp {} {
    return [clock format [clock seconds] -format %Y%m%d%H%M%S]
}

# Use the same transaction inputs for stored procedures and client-side SQL.
proc new_order_input {} {
    return [list [RandomNumber 1 10] [RandomNumber 1 3000] [RandomNumber 5 15] [gettimestamp]]
}

proc payment_input {w_id max_w_id} {
    set d_id [RandomNumber 1 10]
    set remote [expr {[RandomNumber 1 100] > 85}]
    set byname [expr {[RandomNumber 1 100] <= 60}]
    set c_d_id $d_id
    set c_w_id $w_id
    if {$remote} {
        set c_d_id [RandomNumber 1 10]
        set c_w_id [RandomNumber 1 $max_w_id]
        while {$c_w_id == $w_id && $max_w_id != 1} {
            set c_w_id [RandomNumber 1 $max_w_id]
        }
    }
    set name [randname [NURand 255 0 999 123]]
    set c_id [RandomNumber 1 3000]
    if {!$byname} {set name {}}
    return [list $d_id $c_d_id $c_w_id $c_id $byname $name [RandomNumber 1 5000] [gettimestamp]]
}

proc order_status_input {} {
    set d_id [RandomNumber 1 10]
    set name [randname [NURand 255 0 999 123]]
    set c_id [RandomNumber 1 3000]
    set byname [expr {[RandomNumber 1 100] <= 60}]
    if {!$byname} {set name {}}
    return [list $d_id $c_id $byname $name]
}
}
    if {$ob_no_stored_procs} {
        # Client-side SQL for servers where procedure calls are disabled.
        .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {
#NEW ORDER
proc neword { ob_handler no_w_id w_id_input prepare RAISEERROR } {
    global timed
    lassign [new_order_input] no_d_id no_c_id ol_cnt date
    set no_o_all_local 1
    set cust_ware [ obmysql::sel $ob_handler "SELECT c_discount, c_last, c_credit, w_tax FROM customer, warehouse WHERE warehouse.w_id = $no_w_id AND customer.c_w_id = $no_w_id AND customer.c_d_id = $no_d_id AND customer.c_id = $no_c_id" -flatlist ]
    lassign $cust_ware no_c_discount last credit no_w_tax
    obmysqlexec $ob_handler "start transaction"
    set o_id_tax_list [ obmysql::sel $ob_handler "SELECT d_next_o_id, d_tax FROM district WHERE d_id = $no_d_id AND d_w_id = $no_w_id FOR UPDATE" -flatlist ]
    lassign $o_id_tax_list o_id no_d_tax
    obmysqlexec $ob_handler "UPDATE district SET d_next_o_id = d_next_o_id + 1 WHERE d_id = $no_d_id AND d_w_id = $no_w_id"
    set rbk [ RandomNumber 1 99 ]
    set dist_column [format "s_dist_%02d" $no_d_id]
    set loop_counter 1
    while { $loop_counter <= $ol_cnt } {
      if { ($loop_counter eq $ol_cnt) && $rbk eq 1 } {
        set no_ol_i_id 100001
      } else {
        set no_ol_i_id [ RandomNumber 1 100000 ]
      }
      set x [ RandomNumber 1 100 ]
      set no_ol_supply_w_id $no_w_id
      if { $x == 1 && $w_id_input > 1 } {
        set no_o_all_local 0
        while { $no_ol_supply_w_id == $no_w_id } {
          set no_ol_supply_w_id [ RandomNumber 1 $w_id_input ]
        }
      }
      set no_ol_quantity [ RandomNumber 1 10 ]
      set price [ obmysql::sel $ob_handler "SELECT i_price FROM item WHERE i_id = $no_ol_i_id" -flatlist ]
      if { ![llength $price] } {
        obmysql::rollback $ob_handler
        return
      }
      obmysqlexec $ob_handler "UPDATE stock
        SET s_quantity = CASE WHEN s_quantity >= $no_ol_quantity + 10
                              THEN s_quantity - $no_ol_quantity
                              ELSE s_quantity - $no_ol_quantity + 91 END
        WHERE s_i_id = $no_ol_i_id AND s_w_id = $no_ol_supply_w_id"
      set dist [ obmysql::sel $ob_handler "SELECT $dist_column FROM stock WHERE s_i_id = $no_ol_i_id AND s_w_id = $no_ol_supply_w_id" -flatlist ]
      if { ![llength $dist] } {
        obmysql::rollback $ob_handler
        return
      }
      set no_ol_dist_info [lindex $dist 0]
      set no_ol_amount [expr {$no_ol_quantity * [lindex $price 0] * (1 + $no_w_tax + $no_d_tax) * (1 - $no_c_discount)}]
      obmysqlexec $ob_handler "INSERT INTO order_line (ol_o_id, ol_d_id, ol_w_id, ol_number, ol_i_id, ol_supply_w_id, ol_quantity, ol_amount, ol_dist_info) VALUES ($o_id, $no_d_id, $no_w_id, $loop_counter, $no_ol_i_id, $no_ol_supply_w_id, $no_ol_quantity, CAST($no_ol_amount AS DECIMAL(6,2)), '$no_ol_dist_info')"
      incr loop_counter
    }
    obmysqlexec $ob_handler "INSERT INTO orders (o_id, o_d_id, o_w_id, o_c_id, o_entry_d, o_ol_cnt, o_all_local) VALUES ($o_id, $no_d_id, $no_w_id, $no_c_id, $date, $ol_cnt, $no_o_all_local)"
    obmysqlexec $ob_handler "INSERT INTO new_order (no_o_id, no_d_id, no_w_id) VALUES ($o_id, $no_d_id, $no_w_id)"
    obmysql::commit $ob_handler
    if {!$timed} {puts "$no_c_discount,$last,$credit,$no_d_tax,$no_w_tax,$o_id"}
}

#PAYMENT
proc payment { ob_handler p_w_id w_id_input prepare RAISEERROR } {
    global timed
    lassign [payment_input $p_w_id $w_id_input] p_d_id p_c_d_id p_c_w_id p_c_id byname name p_h_amount h_date
    obmysqlexec $ob_handler "start transaction"
    obmysqlexec $ob_handler "UPDATE warehouse SET w_ytd = w_ytd + $p_h_amount WHERE w_id = $p_w_id"
    set w_address_list [ obmysql::sel $ob_handler "SELECT w_street_1, w_street_2, w_city, w_state, w_zip, w_name FROM warehouse WHERE w_id = $p_w_id" -flatlist ]
    lassign $w_address_list p_w_street_1 p_w_street_2 p_w_city p_w_state p_w_zip p_w_name
    obmysqlexec $ob_handler "UPDATE district SET d_ytd = d_ytd + $p_h_amount WHERE d_w_id = $p_w_id AND d_id = $p_d_id"
    set d_address_list [ obmysql::sel $ob_handler "SELECT d_street_1, d_street_2, d_city, d_state, d_zip, d_name FROM district WHERE d_w_id = $p_w_id AND d_id = $p_d_id" -flatlist ]
    lassign $d_address_list p_d_street_1 p_d_street_2 p_d_city p_d_state p_d_zip p_d_name
    if { $byname } {
      set namecnt [ obmysql::sel $ob_handler "SELECT count(c_id) FROM customer WHERE c_last = '$name' AND c_d_id = $p_c_d_id AND c_w_id = $p_c_w_id" -flatlist ]
      set cust_list [ obmysql::sel $ob_handler "SELECT c_first, c_middle, c_id, c_street_1, c_street_2, c_city, c_state, c_zip, c_phone, c_credit, c_credit_lim, c_discount, c_balance, c_since FROM customer WHERE c_w_id = $p_c_w_id AND c_d_id = $p_c_d_id AND c_last = '$name' ORDER BY c_first" -list ]
      set cust_id_to_query [ lindex $cust_list [ expr {($namecnt - 1) / 2} ] ]
      lassign $cust_id_to_query p_c_first p_c_middle p_c_id p_c_street_1 p_c_street_2 p_c_city p_c_state p_c_zip p_c_phone p_c_credit p_c_credit_lim p_c_discount p_c_balance p_c_since
      set p_c_last $name
    } else {
      set cust_id_to_query [ obmysql::sel $ob_handler "SELECT c_first, c_middle, c_last, c_street_1, c_street_2, c_city, c_state, c_zip, c_phone, c_credit, c_credit_lim, c_discount, c_balance, c_since FROM customer WHERE c_w_id = $p_c_w_id AND c_d_id = $p_c_d_id AND c_id = $p_c_id" -flatlist ]
      lassign $cust_id_to_query p_c_first p_c_middle p_c_last p_c_street_1 p_c_street_2 p_c_city p_c_state p_c_zip p_c_phone p_c_credit p_c_credit_lim p_c_discount p_c_balance p_c_since
    }
    if { $p_c_balance eq "" } { set p_c_balance 0 }
    set p_c_balance [ expr {$p_c_balance + $p_h_amount} ]
    set h_data [concat $p_w_name $p_d_name]
    if { $p_c_credit eq "BC" } {
      set c_data [ join [ obmysql::sel $ob_handler "SELECT c_data FROM customer WHERE c_w_id = $p_c_w_id AND c_d_id = $p_c_d_id AND c_id = $p_c_id" -flatlist ]]
      set p_c_new_data [ concat p_c_id $p_c_id p_c_d_id $p_c_d_id p_c_w_id $p_c_w_id p_d_id $p_d_id p_w_id $p_w_id p_h_amount [ format %4.2f $p_h_amount ] h_date $h_date h_data $h_data ]
      set p_c_new_data [ string range [ concat $p_c_new_data $c_data ] 1 [ expr 500 - [ string length $p_c_new_data ] ] ]
      obmysqlexec $ob_handler "UPDATE customer SET c_balance = $p_c_balance, c_data = '$p_c_new_data' WHERE c_w_id = $p_c_w_id AND c_d_id = $p_c_d_id AND c_id = $p_c_id"
    } else {
      obmysqlexec $ob_handler "UPDATE customer SET c_balance = $p_c_balance WHERE c_w_id = $p_c_w_id AND c_d_id = $p_c_d_id AND c_id = $p_c_id"
      set c_data ""
    }
    obmysqlexec $ob_handler "INSERT INTO history (h_c_d_id, h_c_w_id, h_c_id, h_d_id, h_w_id, h_date, h_amount, h_data) VALUES ($p_c_d_id, $p_c_w_id, $p_c_id, $p_d_id, $p_w_id, $h_date, $p_h_amount, '$h_data')"
    obmysql::commit $ob_handler
    if {!$timed} {puts "$p_c_id,$p_c_last,$p_w_street_1,$p_w_street_2,$p_w_city,$p_w_state,$p_w_zip,$p_d_street_1,$p_d_street_2,$p_d_city,$p_d_state,$p_d_zip,$p_c_first,$p_c_middle,$p_c_street_1,$p_c_street_2,$p_c_city,$p_c_state,$p_c_zip,$p_c_phone,$p_c_since,$p_c_credit,$p_c_credit_lim,$p_c_discount,$p_c_balance,$c_data"}
}

#ORDER_STATUS
proc ostat { ob_handler w_id prepare RAISEERROR } {
    global timed
    lassign [order_status_input] d_id c_id byname name
    obmysqlexec $ob_handler "start transaction"
    if { $byname } {
      set namecnt [ obmysql::sel $ob_handler "SELECT count(c_id) FROM customer WHERE c_last = '$name' AND c_d_id = $d_id AND c_w_id = $w_id" -flatlist ]
      set cust_list [ obmysql::sel $ob_handler "SELECT c_balance, c_first, c_middle, c_id FROM customer WHERE c_last = '$name' AND c_d_id = $d_id AND c_w_id = $w_id ORDER BY c_first" -list ]
      set cust_id_to_query [ lindex $cust_list [ expr {($namecnt - 1) / 2} ] ]
      lassign $cust_id_to_query os_c_balance os_c_first os_c_middle c_id
      set os_c_last $name
    } else {
      set cust_id_to_query [ obmysql::sel $ob_handler "SELECT c_balance, c_first, c_middle, c_last FROM customer WHERE c_id = $c_id AND c_d_id = $d_id AND c_w_id = $w_id" -flatlist ]
      lassign $cust_id_to_query os_c_balance os_c_first os_c_middle os_c_last
    }
    set cust_orders [ obmysql::sel $ob_handler "SELECT o_id, o_carrier_id, o_entry_d FROM (SELECT o_id, o_carrier_id, o_entry_d FROM orders where o_d_id = $d_id AND o_w_id = $w_id and o_c_id = $c_id ORDER BY o_id DESC) AS sb LIMIT 1" -flatlist ]
    lassign $cust_orders o_id o_carrier_id o_entry_d
    if {![llength $cust_orders]} {set o_id 0}
    obmysql::sel $ob_handler "SELECT ol_i_id, ol_supply_w_id, ol_quantity, ol_amount, ol_delivery_d FROM order_line WHERE ol_o_id = $o_id AND ol_d_id = $d_id AND ol_w_id = $w_id" -flatlist
    obmysql::commit $ob_handler
    if {!$timed} {puts "$c_id,$os_c_last,$os_c_first,$os_c_middle,$os_c_balance,$o_id,$o_entry_d,$o_carrier_id"}
}

#DELIVERY
proc delivery { ob_handler w_id prepare RAISEERROR } {
    global timed
    set carrier_id [ RandomNumber 1 10 ]
    set date [ gettimestamp ]
    obmysqlexec $ob_handler "start transaction"
    for {set d_d_id 1} {$d_d_id <= 10} {incr d_d_id} {
        set no_o_id [ obmysql::sel $ob_handler "SELECT no_o_id FROM new_order WHERE no_w_id = $w_id AND no_d_id = $d_d_id LIMIT 1" -flatlist ]
        if { $no_o_id eq "" } { break }
        obmysqlexec $ob_handler "DELETE FROM new_order WHERE no_w_id = $w_id AND no_d_id = $d_d_id AND no_o_id = $no_o_id"
        set o_c_id [ list [ obmysql::sel $ob_handler "SELECT o_c_id FROM orders WHERE o_id = $no_o_id AND o_d_id = $d_d_id AND o_w_id = $w_id" -list ]]
        obmysqlexec $ob_handler "UPDATE orders SET o_carrier_id = $carrier_id WHERE o_id = $no_o_id AND o_d_id = $d_d_id AND o_w_id = $w_id"
        obmysqlexec $ob_handler "UPDATE order_line SET ol_delivery_d = str_to_date($date,'%Y%m%d%H%i%s') WHERE ol_o_id = $no_o_id AND ol_d_id = $d_d_id AND ol_w_id = $w_id"
        set d_ol_total [ list [ obmysql::sel $ob_handler "SELECT SUM(ol_amount) FROM order_line WHERE ol_o_id = $no_o_id AND ol_d_id = $d_d_id AND ol_w_id = $w_id" -list ]]
        obmysqlexec $ob_handler "UPDATE customer SET c_balance = c_balance + $d_ol_total WHERE c_id = $o_c_id AND c_d_id = $d_d_id AND c_w_id = $w_id"
    }
    obmysql::commit $ob_handler
    if {!$timed} {puts "$w_id $carrier_id $date"}
}

#STOCK LEVEL
proc slev { ob_handler w_id stock_level_d_id prepare RAISEERROR } {
    global timed
    set threshold [ RandomNumber 10 20 ]
    obmysqlexec $ob_handler "start transaction"
    set d_next_o_id [ list [ obmysql::sel $ob_handler "SELECT d_next_o_id FROM district WHERE d_w_id=$w_id AND d_id=$stock_level_d_id" -list ]]
    set stock_count [ list [ obmysql::sel $ob_handler "SELECT COUNT(DISTINCT (s_i_id)) FROM order_line, stock WHERE ol_w_id = $w_id AND ol_d_id = $stock_level_d_id AND (ol_o_id < $d_next_o_id) AND ol_o_id >= ($d_next_o_id - 20) AND s_w_id = $w_id AND s_i_id = ol_i_id AND s_quantity < $threshold" -list ]]
    obmysql::commit $ob_handler
    if {!$timed} {puts "$stock_count"}
}

}
    } else {
        .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {
proc report_error {transaction raiseerror} {
    global obmysqlstatus
    if {$raiseerror} {error "$transaction : $obmysqlstatus(message)"}
    puts $obmysqlstatus(message)
}

#NEW ORDER
proc neword { ob_handler no_w_id w_id_input prepare RAISEERROR } {
    global obmysqlstatus timed
    lassign [new_order_input] no_d_id no_c_id ol_cnt date
    if {$prepare} {
        catch {obmysqlexec $ob_handler "set @no_w_id=$no_w_id,@w_id_input=$w_id_input,@no_d_id=$no_d_id,@no_c_id=$no_c_id,@ol_cnt=$ol_cnt,@next_o_id=0,@date=str_to_date($date,'%Y%m%d%H%i%s')"}
        catch {obmysqlexec $ob_handler "execute neword_st using @no_w_id,@w_id_input,@no_d_id,@no_c_id,@ol_cnt,@next_o_id,@date"}
    } else {
        obmysqlexec $ob_handler "set @next_o_id = 0"
        catch { obmysqlexec $ob_handler "CALL NEWORD($no_w_id,$w_id_input,$no_d_id,$no_c_id,$ol_cnt,@disc,@last,@credit,@dtax,@wtax,@next_o_id,str_to_date($date,'%Y%m%d%H%i%s'))" }
    }
    if { $obmysqlstatus(code) } {
        report_error "New Order" $RAISEERROR
    } elseif {!$timed} {
        puts [ join [ obmysql::sel $ob_handler "select @disc,@last,@credit,@dtax,@wtax,@next_o_id" -list ] ]
    }
}
#PAYMENT
proc payment { ob_handler p_w_id w_id_input prepare RAISEERROR } {
    global obmysqlstatus timed
    lassign [payment_input $p_w_id $w_id_input] p_d_id p_c_d_id p_c_w_id p_c_id byname name p_h_amount h_date
    if {$prepare} {
        catch {obmysqlexec $ob_handler "set @p_w_id=$p_w_id,@p_d_id=$p_d_id,@p_c_w_id=$p_c_w_id,@p_c_d_id=$p_c_d_id,@p_c_id=$p_c_id,@byname=$byname,@p_h_amount=$p_h_amount,@p_c_last='$name',@p_c_credit=0,@p_c_balance=0,@h_date=str_to_date($h_date,'%Y%m%d%H%i%s')"}
        catch { obmysqlexec $ob_handler "execute payment_st using @p_w_id,@p_d_id,@p_c_w_id,@p_c_d_id,@p_c_id,@byname,@p_h_amount,@p_c_last,@p_c_credit,@p_c_balance,@h_date"}
    } else {
        obmysqlexec $ob_handler "set @p_c_id = $p_c_id, @p_c_last = '$name', @p_c_credit = 0, @p_c_balance = 0"
        catch { obmysqlexec $ob_handler "CALL PAYMENT($p_w_id,$p_d_id,$p_c_w_id,$p_c_d_id,@p_c_id,$byname,$p_h_amount,@p_c_last,@p_w_street_1,@p_w_street_2,@p_w_city,@p_w_state,@p_w_zip,@p_d_street_1,@p_d_street_2,@p_d_city,@p_d_state,@p_d_zip,@p_c_first,@p_c_middle,@p_c_street_1,@p_c_street_2,@p_c_city,@p_c_state,@p_c_zip,@p_c_phone,@p_c_since,@p_c_credit,@p_c_credit_lim,@p_c_discount,@p_c_balance,@p_c_data,str_to_date($h_date,'%Y%m%d%H%i%s'))"}
    }
    if { $obmysqlstatus(code) } {
        report_error "Payment" $RAISEERROR
    } elseif {!$timed} {
        puts [ join [ obmysql::sel $ob_handler "select @p_c_id,@p_c_last,@p_w_street_1,@p_w_street_2,@p_w_city,@p_w_state,@p_w_zip,@p_d_street_1,@p_d_street_2,@p_d_city,@p_d_state,@p_d_zip,@p_c_first,@p_c_middle,@p_c_street_1,@p_c_street_2,@p_c_city,@p_c_state,@p_c_zip,@p_c_phone,@p_c_since,@p_c_credit,@p_c_credit_lim,@p_c_discount,@p_c_balance,@p_c_data" -list ] ]
    }
}
#ORDER_STATUS
proc ostat { ob_handler w_id prepare RAISEERROR } {
    global obmysqlstatus timed
    lassign [order_status_input] d_id c_id byname name
    if {$prepare} {
        catch {obmysqlexec $ob_handler "set @os_w_id=$w_id,@dos_d_id=$d_id,@os_c_id=$c_id,@byname=$byname,@os_c_last='$name'"}
        catch {obmysqlexec $ob_handler "execute ostat_st using @os_w_id,@dos_d_id,@os_c_id,@byname,@os_c_last"}
    } else {
        obmysqlexec $ob_handler "set @os_c_id = $c_id, @os_c_last = '$name'"
        catch { obmysqlexec $ob_handler "CALL OSTAT($w_id,$d_id,@os_c_id,$byname,@os_c_last,@os_c_first,@os_c_middle,@os_c_balance,@os_o_id,@os_entdate,@os_o_carrier_id)"}
    }
    if { $obmysqlstatus(code) } {
        report_error "Order Status" $RAISEERROR
    } elseif {!$timed} {
        puts [ join [ obmysql::sel $ob_handler "select @os_c_id,@os_c_last,@os_c_first,@os_c_middle,@os_c_balance,@os_o_id,@os_entdate,@os_o_carrier_id" -list ] ]
    }
}
#DELIVERY
proc delivery { ob_handler w_id prepare RAISEERROR } {
    global obmysqlstatus timed
    set carrier_id [ RandomNumber 1 10 ]
    set date [ gettimestamp ]
    if {$prepare} {
        catch {obmysqlexec $ob_handler "set @d_w_id=$w_id,@d_o_carrier_id=$carrier_id,@timestamp=str_to_date($date,'%Y%m%d%H%i%s')"}
        catch {obmysqlexec $ob_handler "execute delivery_st using @d_w_id,@d_o_carrier_id,@timestamp"}
    } else {
        catch { obmysqlexec $ob_handler "CALL DELIVERY($w_id,$carrier_id,str_to_date($date,'%Y%m%d%H%i%s'))"}
    }
    if { $obmysqlstatus(code) } {
        report_error "Delivery" $RAISEERROR
    } elseif {!$timed} {
        puts "$w_id $carrier_id $date"
    }
}
#STOCK LEVEL
proc slev { ob_handler w_id stock_level_d_id prepare RAISEERROR } {
    global obmysqlstatus timed
    set threshold [ RandomNumber 10 20 ]
    if {$prepare} {
        catch {obmysqlexec $ob_handler "set @st_w_id=$w_id,@st_d_id=$stock_level_d_id,@threshold=$threshold"}
        catch {obmysqlexec $ob_handler "execute slev_st using @st_w_id,@st_d_id,@threshold"}
    } else {
        catch {obmysqlexec $ob_handler "CALL SLEV($w_id,$stock_level_d_id,$threshold,@stock_count)"}
    }
    if { $obmysqlstatus(code) } {
        report_error "Stock Level" $RAISEERROR
    } elseif {!$timed} {
        puts [ join [ obmysql::sel $ob_handler "select @stock_count" -list ] ]
    }
}

proc prep_statement { ob_handler statement_st } {
    switch $statement_st {
        slev_st {
            obmysqlexec $ob_handler "prepare slev_st from 'CALL SLEV(?,?,?,@stock_count)'"
        }
        delivery_st {
            obmysqlexec $ob_handler "prepare delivery_st from 'CALL DELIVERY(?,?,?)'"
        }
        ostat_st {
            obmysqlexec $ob_handler "prepare ostat_st from 'CALL OSTAT(?,?,?,?,?,@os_c_first,@os_c_middle,@os_c_balance,@os_o_id,@os_entdate,@os_o_carrier_id)'"
        }
        payment_st {
            obmysqlexec $ob_handler "prepare payment_st from 'CALL PAYMENT(?,?,?,?,?,?,?,?,@p_w_street_1,@p_w_street_2,@p_w_city,@p_w_state,@p_w_zip,@p_d_street_1,@p_d_street_2,@p_d_city,@p_d_state,@p_d_zip,@p_c_first,@p_c_middle,@p_c_street_1,@p_c_street_2,@p_c_city,@p_c_state,@p_c_zip,@p_c_phone,@p_c_since,?,@p_c_credit_lim,@p_c_discount,?,@p_c_data,?)'"
        }
        neword_st {
            obmysqlexec $ob_handler "prepare neword_st from 'CALL NEWORD(?,?,?,?,?,@disc,@last,@credit,@dtax,@wtax,?,?)'"
        }
    }
}
}
    }
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {

# Each client owns its connections. A pool selects a prepared call by policy.
proc open_pool {} {
    set pool [get_connect_xml ob]
    set handles {}
    try {
        dict for {name settings} [dict get $pool connections] {
            set user [dict get $settings ob_user]
            if {[dict exists $settings ob_tenant] && [dict get $settings ob_tenant] ne ""} {
                append user @ [dict get $settings ob_tenant]
            }
            if {[dict exists $settings ob_cluster] && [dict get $settings ob_cluster] ne ""} {
                append user # [dict get $settings ob_cluster]
            }
            set pass [dict getdef $settings ob_pass {}]
            set handle [ConnectToOceanBase [dict get $settings ob_host] [dict get $settings ob_port] \
                [dict get $settings ob_ssl_options] $user $pass [dict get $settings ob_dbase]]
            dict set handles $name $handle
        }
        set routes {}
        foreach request {neworder payment delivery stocklevel orderstatus} statement {neword_st payment_st delivery_st slev_st ostat_st} {
            set rule [dict get $pool sprocs $request]
            set targets {}
            foreach name [dict get $rule connections] {
                set handle [dict get $handles $name]
                prep_statement $handle $statement
                lappend targets $handle
            }
            if {![llength $targets]} {error "No connection configured for $request"}
            dict set routes $request [list [dict get $rule policy] $targets]
        }
        return [list [dict values $handles] $routes]
    } on error {message options} {
        foreach handle [dict values $handles] {catch {obmysqlclose $handle}}
        return -options $options $message
    }
}

proc run_client {clientname} {
    global host port ssl_options user password db total_iterations prepare RAISEERROR KEYANDTHINK
    global timed async_scale async_verbose connect_pool myposition totalvirtualusers allwarehouses
    set connection [ConnectToOceanBase $host $port $ssl_options $user $password $db]
    set handles {}
    try {
        if {$connect_pool} {
            lassign [open_pool] handles routes
            foreach request {neworder payment delivery stocklevel orderstatus} {set count($request) 0}
        } elseif {$prepare} {
            foreach st {neword_st payment_st delivery_st slev_st ostat_st} {
                prep_statement $connection $st
            }
        }
        # Query the full positive warehouse range, including prebuilt schemas.
        set w_id_input [obmysql::sel $connection "select max(w_id) from warehouse where w_id between 1 and 2147483647" -flatlist]
        set d_id_input [obmysql::sel $connection "select max(d_id) from district where d_w_id between 1 and 2147483647" -flatlist]
        #2.4.1.1 set warehouse_id stays constant for a given terminal
        set w_id [RandomNumber 1 $w_id_input]
        set stock_level_d_id [RandomNumber 1 $d_id_input]
        puts "Processing $total_iterations transactions..."
        for {set it 0} {$it < $total_iterations} {incr it} {
            if {[tsv::get application abort]} {break}
            set choice [RandomNumber 1 23]
            if {$choice <= 10} {
                set request neworder
                set key 18
                set think 12
            } elseif {$choice <= 20} {
                set request payment
                set key 3
                set think 12
            } elseif {$choice == 21} {
                set request delivery
                set key 2
                set think 10
            } elseif {$choice == 22} {
                set request stocklevel
                set key 2
                set think 5
            } else {
                set request orderstatus
                set key 2
                set think 5
            }
            if {!$timed} {puts $request}
            if {$async_scale && $async_verbose} {puts "$clientname:w_id:$w_id:$request"}
            if {$KEYANDTHINK} {
                if {$async_scale} {
                    async_keytime $key $clientname $request $async_verbose
                } else {keytime $key}
                if {[tsv::get application abort]} {break}
            }
            if {$connect_pool} {
                lassign [dict get $routes $request] policy targets
                set handle [pick_cursor $policy $targets $count($request) [llength $targets]]
            } else {
                set handle $connection
            }
            switch $request {
                neworder {neword $handle $w_id $w_id_input $prepare $RAISEERROR}
                payment {payment $handle $w_id $w_id_input $prepare $RAISEERROR}
                delivery {delivery $handle $w_id $prepare $RAISEERROR}
                stocklevel {slev $handle $w_id $stock_level_d_id $prepare $RAISEERROR}
                orderstatus {ostat $handle $w_id $prepare $RAISEERROR}
            }
            if {$connect_pool} {incr count($request)}
            if {$KEYANDTHINK} {
                if {[tsv::get application abort]} {break}
                if {$async_scale} {
                    async_thinktime $think $clientname $request $async_verbose
                } else {thinktime $think}
            }
        }
        if {$connect_pool && $timed} {
            set counts [list $count(neworder) $count(payment) $count(delivery) $count(stocklevel) $count(orderstatus)]
            if {$async_scale} {
                printclientcountasync $clientname {*}$counts
            } else {
                printclientcountsync $myposition {*}$counts
            }
        }
    } finally {
        foreach handle $handles {catch {obmysqlclose $handle}}
        obmysqlclose $connection
    }
}

proc wait_minutes {minutes} {
    for {set elapsed 0} {$elapsed < $minutes * 60} {incr elapsed} {
        if {[tsv::get application abort]} {return false}
        after 1000
        if {($elapsed + 1) % 60 == 0} {puts "[expr {($elapsed + 1) / 60}] minutes complete ..."}
    }
    return [expr {![tsv::get application abort]}]
}

proc snapshot {handle} {
    set trans [obmysql::sel $handle {SELECT SUM(VALUE) FROM oceanbase.GV$SYSSTAT
        WHERE NAME IN ('trans commit count', 'trans rollback count')} -flatlist]
    if {![string is entier -strict $trans]} {error "OceanBase transaction counter unavailable"}
    set orders [obmysql::sel $handle "select sum(d_next_o_id) from district where d_w_id between 1 and 2147483647" -flatlist]
    if {![string is entier -strict $orders]} {error "OceanBase district order count unavailable"}
    return [list $trans $orders]
}

#RUN TPC-C
if {$timed} {
    if {[chk_thread] eq "FALSE"} {error "The timed driver requires a threaded interpreter"}
    lassign [findvuposition] myposition totalvirtualusers
} else {
    set myposition 0
}
switch $myposition {
    1 {
        if {$mode eq "Local" || $mode eq "Primary"} {
            try {
                set monitor [ConnectToOceanBase $host $port $ssl_options $user $password $db]
                obmysql::autocommit $monitor 1
                lassign [lindex [obmysql::sel $monitor "SELECT VERSION(), @@version_comment" -list] 0] version comment
                puts "DBVersion:$version VersionComment:$comment"
                if {$connect_pool} {
                    if {$async_scale} {
                        initializeclientcountasync $totalvirtualusers $async_client
                    } else {
                        initializeclientcountsync $totalvirtualusers
                    }
                }
                puts "Beginning rampup time of $rampup minutes"
                if {![wait_minutes $rampup]} {return}
                puts "Rampup complete, Taking start Transaction Count."
                lassign [snapshot $monitor] start_trans start_nopm
                puts "Timing test period of $duration in minutes"
                if {![wait_minutes $duration]} {return}
                puts "Test complete, Taking end Transaction Count."
                lassign [snapshot $monitor] end_trans end_nopm
                set tpm [expr {($end_trans - $start_trans) / $duration}]
                set nopm [expr {($end_nopm - $start_nopm) / $duration}]
                puts "[expr {$totalvirtualusers - 1}] Active Virtual Users configured"
                puts [testresult $nopm $tpm OceanBase]
            } on error {message options} {
                tsv::set application abort 1
                return -options $options $message
            } finally {
                if {[info exists monitor]} {catch {obmysqlclose $monitor}}
            }
            tsv::set application abort 1
            if {$mode eq "Primary"} {thread::send -async $MASTER {remote_command ed_kill_vusers}}
            if {$connect_pool} {
                set ramp_ms [expr {$rampup * 60000}]
                set duration_ms [expr {$duration * 60000}]
                if {$async_scale} {
                    getclienttpmasync $ramp_ms $duration_ms $totalvirtualusers $async_client
                } else {
                    getclienttpmsync $ramp_ms $duration_ms $totalvirtualusers
                }
            }
        } else {
            puts "Operating in Replica Mode, No Snapshots taken..."
        }
    }
    default {
        if {$async_scale} {
            promise::async simulate_client {clientname delay} {
                async_time $delay
                if {[tsv::get application abort]} {return "$clientname:abort before login"}
                run_client $clientname
                return "$clientname:complete"
            }
            set clients {}
            for {set ac 1} {$ac <= $async_client} {incr ac} {
                set name "vuser$myposition:ac$ac"
                lappend clients [simulate_client $name [expr {$ac * $async_delay}]]
            }
            puts "Started $async_client asynchronous clients"
            set results [promise::eventloop [promise::all $clients]]
            if {$async_verbose} {foreach result $results {puts $result}}
            puts "All asynchronous clients complete"
        } else {
            run_client {}
        }
    }
}}
}

proc delete_obtpcc {} {
    global configoceanbase maxvuser suppo ntimes _ED
    setlocaltpccvars $configoceanbase
    set ob_ssl_options [check_ob_ssl $configoceanbase]
    set ob_user [ob_username $ob_user $ob_tenant $ob_cluster]
    set ob_pass [ob_password $ob_pass]
    if {$ob_dbase eq "" || [regexp {[`\x00]} $ob_dbase]} {error "Invalid OceanBase database name"}
    set message "Delete the OceanBase TPROC-C schema in database $ob_dbase\non $ob_host:$ob_port as $ob_user?"
    if {[tk_messageBox -title "Delete Schema" -icon question -type yesno -message $message] ne "yes"} {return}
    set maxvuser 1
    set suppo 1
    set ntimes 1
    ed_edit_clear
    set _ED(packagekeyname) "TPROC-C deletion"
    if {[catch {load_virtual} message]} {
        puts "Failed to create threads for schema deletion: $message"
        return
    }
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end "#!/usr/local/bin/tclsh9.0\n"
    ob_connection_script
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {
proc drop_tpcc {host port ssl_options user password db} {
    set ob_handler [ConnectToOceanBase $host $port $ssl_options $user $password]
    try {
        obmysqlexec $ob_handler "DROP DATABASE `$db`"
        puts "$db TPROC-C Schema has been deleted successfully."
    } finally {
        obmysqlclose $ob_handler
    }
}
}
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end [list drop_tpcc $ob_host $ob_port $ob_ssl_options $ob_user $ob_pass $ob_dbase]
}

proc check_obtpcc {} {
    global configoceanbase maxvuser suppo ntimes _ED
    setlocaltpccvars $configoceanbase
    set ob_ssl_options [check_ob_ssl $configoceanbase]
    set ob_user [ob_username $ob_user $ob_tenant $ob_cluster]
    set ob_pass [ob_password $ob_pass]
    if {$ob_dbase eq "" || [regexp {[`\x00]} $ob_dbase]} {error "Invalid OceanBase database name"}
    set message "Check the OceanBase TPROC-C schema in database $ob_dbase\non $ob_host:$ob_port as $ob_user?"
    if {[tk_messageBox -title "Check Schema" -icon question -type yesno -message $message] ne "yes"} {return}
    set maxvuser 1
    set suppo 1
    set ntimes 1
    ed_edit_clear
    set _ED(packagekeyname) "TPROC-C check"
    if {[catch {load_virtual} message]} {
        puts "Failed to create threads for schema check: $message"
        return
    }
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end "#!/usr/local/bin/tclsh9.0\n"
    ob_connection_script
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end {
proc check_tpcc {host port ssl_options user password dbase count_ware} {
    puts "Checking $dbase TPROC-C schema"
    set tables [ dict create warehouse $count_ware customer [ expr {$count_ware * 30000} ] district [ expr {$count_ware * 10} ] history [ expr {$count_ware * 30000} ] item 100000 new_order [ expr {$count_ware * 9000 * 0.90} ] order_line [ expr {$count_ware * 300000 * 0.99} ] orders [ expr {$count_ware * 30000} ] stock [ expr {$count_ware * 100000} ] ]
    set ob_handler [ConnectToOceanBase $host $port $ssl_options $user $password $dbase]
    try {
        puts "Check tables and indices"
        set existing [obmysql::sel $ob_handler "SHOW TABLES" -flatlist]
        dict for {table expected} $tables {
            if {[lsearch -exact -nocase $existing $table] < 0} {
                error "TPROC-C Schema check failed, missing table $table in $dbase"
            }
            # The TPROC-C history primary key is optional.
            if {$table ne "history" && ![llength [obmysql::sel $ob_handler "SHOW INDEX FROM $table" -list]]} {
                error "TPROC-C Schema check failed, no index on $table in $dbase"
            }
            set count [obmysql::sel $ob_handler "SELECT COUNT(*) FROM $table" -flatlist]
            if {$count < $expected} {
                error "TPROC-C Schema check failed, $table in $dbase has $count rows, expected at least $expected"
            }
        }
        set w_id_input [obmysql::sel $ob_handler "select max(w_id) from warehouse where w_id between 1 and 2147483647" -flatlist]
        if {$count_ware != $w_id_input} {
            error "TPROC-C Schema check failed, $dbase has $w_id_input warehouses, expected $count_ware"
        }
        puts "Check procedures"
        foreach sp {delivery neword ostat payment slev} {
            if {![llength [obmysql::sel $ob_handler "SHOW CREATE PROCEDURE $sp" -list]]} {
                error "TPROC-C Schema check failed, missing procedure $sp in $dbase"
            }
        }
        # Sample up to eleven warehouses, including the first and last.
        obmysqlexec $ob_handler "CREATE TEMPORARY TABLE temp_w (t_w_id INT)"
        set samples {1}
        for {set i 1} {$i <= 10} {incr i} {
            lappend samples [expr {max(1, round($w_id_input * $i / 10.0))}]
        }
        foreach id [lsort -unique -integer $samples] {
            obmysqlexec $ob_handler "INSERT INTO temp_w VALUES ($id)"
        }
        obmysqlexec $ob_handler "CREATE TEMPORARY TABLE temp_w_b AS SELECT * FROM temp_w"
        puts "Check consistency 1"
        set rows [obmysql::sel $ob_handler "select d_w_id, (w_ytd - sum(d_ytd)) diff from warehouse, district where d_w_id=w_id group by d_w_id, w_ytd having (w_ytd - sum(d_ytd)) != 0" -flatlist]
        if {[llength $rows]} {error "TPROC-C Schema check failed $dbase schema consistency check 1 failed"}
        puts "Check consistency 2"
        set rows [obmysql::sel $ob_handler "select * from (select d_w_id, d_id, max(o_id) AS ORDER_MAX, (d_next_o_id - 1) AS ORDER_NEXT from district, orders where d_w_id = o_w_id and d_id = o_d_id and d_w_id in (select t_w_id from temp_w) group by d_w_id, d_id, (d_next_o_id - 1)) dt where dt.ORDER_NEXT != dt.ORDER_MAX" -flatlist]
        if {[llength $rows]} {error "TPROC-C Schema check failed $dbase schema consistency check 2 failed"}
        puts "Check consistency 3"
        set rows [obmysql::sel $ob_handler "select * from (select count(*) as nocount, (max(no_o_id) - min(no_o_id) + 1) as total from new_order group by no_w_id, no_d_id) dt where nocount != total" -flatlist]
        if {[llength $rows]} {error "TPROC-C Schema check failed $dbase schema consistency check 3 failed"}
        puts "Check consistency 4"
        set rows [obmysql::sel $ob_handler "select * from (select o_w_id, o_d_id, sum(o_ol_cnt) as ol_sum from orders, temp_w where o_w_id = t_w_id group by o_w_id, o_d_id) consist1, (select ol_w_id, ol_d_id, count(*) as ol_count from order_line, temp_w_b where ol_w_id = t_w_id group by ol_w_id, ol_d_id) consist2 where o_w_id = ol_w_id and o_d_id = ol_d_id and ol_sum != ol_count" -flatlist]
        if {[llength $rows]} {error "TPROC-C Schema check failed $dbase schema consistency check 4 failed"}
        puts "$dbase TPROC-C Schema has been checked successfully."
    } finally {
        obmysqlclose $ob_handler
    }
}
}
    .ed_mainFrame.mainwin.textFrame.left.text fastinsert end [list check_tpcc $ob_host $ob_port $ob_ssl_options $ob_user $ob_pass $ob_dbase $ob_count_ware]
}
